%% ===============================================================
% hpo_LRTV_HardProj_lambdaTV.m
% 超参数寻优：对 LRTV Hard-Projection 的 lambda_tv 执行网格/列表搜索
% 同时支持两种模式：
%   (A) random 模式：随机丢失 10%~90%（noiseLevel=1..9 对应缺失10%..90%）
%   (B) mask  模式：从 maskRoot 读取遮蔽矩阵 *.mat（变量 mask，1=观测0=缺失）
%
% 依赖：
%   - lrtv_mc_admm.m（HARD-PROJECTION 版本）
%   - Core_files 目录下：PSNR.m、SSIM_masked_gray.m 等
%
% 结果结构化保存（默认只存指标，不存重建图，避免 HPO 占用巨大磁盘）：
%   outBase/
%     random/
%       lT_xxx/
%         <sample>/
%            <sample>_missing_10.mat ...
%       summary_random.mat
%       summary_random.csv
%       best_random.mat
%     mask/
%       lT_xxx/
%         <sample>/<shape>/
%            <sample>_<shape>_<maskStem>.mat ...
%       summary_mask.mat
%       summary_mask.csv
%       best_mask.mat
%
% ===============================================================

clear; clc; close all;

%% ------------------ 路径：按需修改 ------------------
addpath('Core_files');        % PSNR.m / SSIM_masked_gray.m 等
% addpath('...lrtv_mc_admm.m所在目录...'); % 若求解器不在当前路径，请自行 addpath

imgRoot  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\低秩加TV先验模型 - 改进版本\image_data';
maskRoot = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\低秩加TV先验模型 - 改进版本\MASK';

outBase  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\低秩加TV先验模型 - 改进版本\HPO_LRTV_lambdaTV';
if ~exist(outBase,'dir'), mkdir(outBase); end

outRandom = fullfile(outBase, 'random');
outMask   = fullfile(outBase, 'mask');
if ~exist(outRandom,'dir'), mkdir(outRandom); end
if ~exist(outMask,'dir'), mkdir(outMask); end

%% ------------------ HPO 配置 ------------------
% 固定 lambda_nuc，只搜 lambda_tv
lambda_nuc = 0.01;

% lambda_tv 搜索列表（建议你按需要改密度/范围）
% 例如线性：1e-6:1e-6:1e-5
% 或对数：logspace(-6,-3,13)
lambdaTvList = [ (1:9)*1e-7, (1:9)*1e-6, (1:5)*1e-5 ];

% 可选：去重 + 升序（一般不需要，但更规范）
lambdaTvList = unique(lambdaTvList,'sorted');

% 求解器参数（与阈值无关）
opts               = struct();
opts.mu1           = 1e-3;
opts.mu2           = 1e-3;
opts.maxit         = 300;
opts.tol           = 1e-5;
opts.cg_maxit      = 200;
opts.cg_tol        = 5e-5;
opts.verbose       = 0;          % HPO 建议关掉或调小
opts.tv_model      = 'iso';      % 'aniso' 或 'iso'

% 若你的内核仍保留 over-relax / dual-damp，则保留；否则无影响
opts.over_relax    = 1.6;
opts.dual_damp     = 0.9;

% 模式开关：true/false
runRandomMode = true;
runMaskMode   = true;

% 是否保存每次的重建图像 Xrecover（HPO 通常不建议开；若要开则磁盘会爆炸）
saveRecon = false;

%% ------------------ 扫描图像 ------------------
imgInfo = dir(fullfile(imgRoot, '*.tif'));
assert(~isempty(imgInfo), '图像目录下未找到任何 .tif：%s', imgRoot);

% random 模式缓存：保证每个 lambda_tv 对应同一组随机掩码
XfullCache = cell(numel(imgInfo),1);
ind0Cache  = cell(numel(imgInfo),1);

if runRandomMode
    rng(2017); % 固定随机性：保证每次运行可复现
    for pi = 1:numel(imgInfo)
        imgName = imgInfo(pi).name;
        I = imread(fullfile(imgRoot, imgName));
        if ndims(I)==3, I = rgb2gray(I); end
        XfullCache{pi} = double(I);

        [H,W] = size(XfullCache{pi});
        ind0Cache{pi}  = uint8(randi(10, H, W) - 1); % {0..9}，uint8 降内存
    end
end

%% ======================================================================
%  (A) RANDOM MODE：随机缺失 10%~90% 的 HPO（搜索 lambda_tv）
%      noiseLevel = 1..9  <-> 缺失率 = 10%..90%
% ======================================================================
if runRandomMode
    fprintf('\n==================== HPO: RANDOM MODE (lambda_tv) ====================\n');

    noiseLevels = 1:9;
    missingPctList = noiseLevels * 10; % 10..90

    % 记录到表：每行 = (lambda_tv, sample, missingPct) 的一次实验
    Mode   = {};
    Ltv    = [];
    Sample = {};
    Setting1 = [];      % missingPct
    PSNRv  = [];
    SSIMv  = [];
    IterV  = [];

    for li = 1:numel(lambdaTvList)
        lambda_tv = lambdaTvList(li);
        lTTag = val_to_tag(lambda_tv);
        lTDir = fullfile(outRandom, ['lT_' lTTag]);
        if ~exist(lTDir,'dir'), mkdir(lTDir); end

        fprintf('\n---- [RANDOM] lambda_tv = %.6g (%d/%d) ----\n', lambda_tv, li, numel(lambdaTvList));

        for pi = 1:numel(imgInfo)
            imgName = imgInfo(pi).name;
            sampleStem = imgName(1:end-4);

            % sample 子目录（按样本）
            sampleDir = fullfile(lTDir, sampleStem);
            if ~exist(sampleDir,'dir'), mkdir(sampleDir); end

            Xfull = XfullCache{pi};
            ind0  = ind0Cache{pi};

            for ni = 1:numel(noiseLevels)
                noiseLevel = noiseLevels(ni);
                missingPct = missingPctList(ni);

                % noiseLevel=1 -> 缺失10%，noiseLevel=9 -> 缺失90%
                thr   = 10 - noiseLevel;     % thr=9..1
                Omega = (ind0 < thr);        % 1=观测，0=缺失
                Omega = logical(Omega);

                Mobs = Xfull .* Omega;

                saveName = sprintf('%s_missing_%d.mat', sampleStem, missingPct);
                savePath = fullfile(sampleDir, saveName);

                if exist(savePath,'file')
                    S = load(savePath);
                    Psnr = S.Psnr;
                    Ssim_local = S.Ssim_local;
                    it = S.it;
                else
                    try
                        [Xrecover, out] = lrtv_mc_admm(Mobs, Omega, lambda_nuc, lambda_tv, opts);
                        Xrecover = max(min(Xrecover,255),0);
                        it = numel(out.hist.obj);

                        % 仅缺失区评估（直接用 ~Omega）
                        Psnr       = PSNR(Xfull, Xrecover, ~Omega);
                        Ssim_local = SSIM_masked_gray(Xfull, Xrecover, ~Omega);

                        if saveRecon
                            save(savePath, 'Xrecover','Psnr','Ssim_local', ...
                                'lambda_nuc','lambda_tv','opts','it', ...
                                'missingPct','noiseLevel','imgName');
                        else
                            save(savePath, 'Psnr','Ssim_local', ...
                                'lambda_nuc','lambda_tv','opts','it', ...
                                'missingPct','noiseLevel','imgName');
                        end
                    catch ME
                        warning('  [RANDOM] 失败：%s | miss=%d%% | %s', sampleStem, missingPct, ME.message);
                        Psnr = NaN; Ssim_local = NaN; it = NaN;
                        save(savePath, 'Psnr','Ssim_local','lambda_nuc','lambda_tv','it', ...
                            'missingPct','noiseLevel','imgName','ME');
                    end
                end

                % 记录到汇总表
                Mode{end+1,1}      = 'random';
                Ltv(end+1,1)       = lambda_tv;
                Sample{end+1,1}    = sampleStem;
                Setting1(end+1,1)  = missingPct;
                PSNRv(end+1,1)     = Psnr;
                SSIMv(end+1,1)     = Ssim_local;
                IterV(end+1,1)     = it;

                fprintf('  - %s | miss=%d%% | PSNR=%.2f | SSIM=%.4f | it=%g\n', ...
                        sampleStem, missingPct, Psnr, Ssim_local, it);
            end
        end
    end

    % summary table
    T_random = table(Mode, Ltv, Sample, Setting1, PSNRv, SSIMv, IterV, ...
        'VariableNames', {'mode','lambda_tv','sample','missingPct','psnr','ssim','it'});

    uniqueMissing = unique(T_random.missingPct);
    meanPSNR = nan(numel(lambdaTvList), numel(uniqueMissing));
    meanSSIM = nan(numel(lambdaTvList), numel(uniqueMissing));

    for li = 1:numel(lambdaTvList)
        for j = 1:numel(uniqueMissing)
            sel = (abs(T_random.lambda_tv - lambdaTvList(li))<1e-18) & (T_random.missingPct == uniqueMissing(j));
            meanPSNR(li,j) = mean(T_random.psnr(sel), 'omitnan');
            meanSSIM(li,j) = mean(T_random.ssim(sel), 'omitnan');
        end
    end

    % best lambda_tv per missingPct：按 meanPSNR 最大；并列按 meanSSIM
    bestLtvPerMissing = nan(numel(uniqueMissing),1);
    for j = 1:numel(uniqueMissing)
        [~, idxMax] = max(meanPSNR(:,j));
        candidates = find(meanPSNR(:,j) == meanPSNR(idxMax,j));
        if numel(candidates) > 1
            [~, kk] = max(meanSSIM(candidates,j));
            idxMax = candidates(kk);
        end
        bestLtvPerMissing(j) = lambdaTvList(idxMax);
    end

    % overall best：跨所有 missingPct 与样本，取 mean PSNR 最大
    overallMeanPSNR = nan(numel(lambdaTvList),1);
    overallMeanSSIM = nan(numel(lambdaTvList),1);
    for li = 1:numel(lambdaTvList)
        sel = abs(T_random.lambda_tv - lambdaTvList(li))<1e-18;
        overallMeanPSNR(li) = mean(T_random.psnr(sel), 'omitnan');
        overallMeanSSIM(li) = mean(T_random.ssim(sel), 'omitnan');
    end
    [~, idxBestOverall] = max(overallMeanPSNR);
    bestLtvOverall_random = lambdaTvList(idxBestOverall);

    save(fullfile(outRandom, 'summary_random.mat'), ...
        'T_random','lambdaTvList','uniqueMissing','meanPSNR','meanSSIM', ...
        'bestLtvPerMissing','overallMeanPSNR','overallMeanSSIM','bestLtvOverall_random','lambda_nuc');

    writetable(T_random, fullfile(outRandom, 'summary_random.csv'));

    best_random = struct();
    best_random.bestLtvPerMissing = bestLtvPerMissing;
    best_random.uniqueMissing     = uniqueMissing;
    best_random.bestLtvOverall    = bestLtvOverall_random;
    best_random.overallMeanPSNR   = overallMeanPSNR;
    best_random.overallMeanSSIM   = overallMeanSSIM;
    best_random.lambda_nuc        = lambda_nuc;
    save(fullfile(outRandom, 'best_random.mat'), 'best_random');

    fprintf('\n[RANDOM] ✅ 完成。Overall best lambda_tv = %.6g\n', bestLtvOverall_random);
end

%% ======================================================================
%  (B) MASK MODE：读取 maskRoot 的 HPO（搜索 lambda_tv）
% ======================================================================
if runMaskMode
    fprintf('\n===================== HPO: MASK MODE (lambda_tv) =====================\n');

    shapeDirsAll = dir(maskRoot);
    isShapeDir   = [shapeDirsAll.isdir] & ~ismember({shapeDirsAll.name},{'.','..'});
    shapeDirs    = shapeDirsAll(isShapeDir);
    assert(~isempty(shapeDirs), '掩码根目录下未找到任何形状子文件夹：%s', maskRoot);

    % 记录到表：每行 = (lambda_tv, sample, shape, maskFile) 的一次实验
    Mode   = {};
    Ltv    = [];
    Sample = {};
    Shape  = {};
    MaskID = {};
    PSNRv  = [];
    SSIMv  = [];
    IterV  = [];

    for li = 1:numel(lambdaTvList)
        lambda_tv = lambdaTvList(li);
        lTTag = val_to_tag(lambda_tv);
        lTDir = fullfile(outMask, ['lT_' lTTag]);
        if ~exist(lTDir,'dir'), mkdir(lTDir); end

        fprintf('\n---- [MASK] lambda_tv = %.6g (%d/%d) ----\n', lambda_tv, li, numel(lambdaTvList));

        for pi = 1:numel(imgInfo)
            imgName = imgInfo(pi).name;
            imgPath = fullfile(imgRoot, imgName);

            I = imread(imgPath);
            if ndims(I)==3, I = rgb2gray(I); end
            Xfull = double(I);
            [H,W] = size(Xfull);

            sampleStem = imgName(1:end-4);

            % 样本输出目录
            sampleOut = fullfile(lTDir, sampleStem);
            if ~exist(sampleOut,'dir'), mkdir(sampleOut); end

            for si = 1:numel(shapeDirs)
                shapeName = shapeDirs(si).name;
                shapePath = fullfile(maskRoot, shapeName);

                shapeOut = fullfile(sampleOut, shapeName);
                if ~exist(shapeOut,'dir'), mkdir(shapeOut); end

                mats = dir(fullfile(shapePath, '*.mat'));
                if isempty(mats)
                    warning('形状文件夹无 .mat：%s（跳过）', shapePath);
                    continue;
                end

                for ki = 1:numel(mats)
                    matName = mats(ki).name;
                    matPath = fullfile(mats(ki).folder, matName);
                    maskStem = regexprep(matName, '\.mat$','');

                    saveName = sprintf('%s_%s_%s.mat', sampleStem, shapeName, maskStem);
                    savePath = fullfile(shapeOut, saveName);

                    if exist(savePath,'file')
                        S = load(savePath);
                        Psnr = S.Psnr;
                        Ssim_local = S.Ssim_local;
                        it = S.it;
                    else
                        S = load(matPath);
                        if ~isfield(S,'mask')
                            warning('    [skip] %s 缺少变量 mask', matPath);
                            continue;
                        end
                        Omega = S.mask;
                        if ~islogical(Omega)
                            warning('    [skip] %s 的 mask 不是 logical', matPath);
                            continue;
                        end
                        if ~isequal(size(Omega), [H, W])
                            warning('    [skip] %s 的 mask 尺寸与图像不一致', matPath);
                            continue;
                        end

                        Mobs = Xfull .* Omega;

                        try
                            [Xrecover, out] = lrtv_mc_admm(Mobs, Omega, lambda_nuc, lambda_tv, opts);
                            Xrecover = max(min(Xrecover,255),0);
                            it = numel(out.hist.obj);

                            Psnr       = PSNR(Xfull, Xrecover, ~Omega);
                            Ssim_local = SSIM_masked_gray(Xfull, Xrecover, ~Omega);

                            if saveRecon
                                save(savePath, 'Xrecover','Psnr','Ssim_local', ...
                                    'lambda_nuc','lambda_tv','opts','it', ...
                                    'imgName','shapeName','matName');
                            else
                                save(savePath, 'Psnr','Ssim_local', ...
                                    'lambda_nuc','lambda_tv','opts','it', ...
                                    'imgName','shapeName','matName');
                            end
                        catch ME
                            warning('  [MASK] 失败：%s | %s | %s | %s', sampleStem, shapeName, maskStem, ME.message);
                            Psnr = NaN; Ssim_local = NaN; it = NaN;
                            save(savePath, 'Psnr','Ssim_local','lambda_nuc','lambda_tv','it', ...
                                'imgName','shapeName','matName','ME');
                        end
                    end

                    Mode{end+1,1}   = 'mask';
                    Ltv(end+1,1)    = lambda_tv;
                    Sample{end+1,1} = sampleStem;
                    Shape{end+1,1}  = shapeName;
                    MaskID{end+1,1} = maskStem;
                    PSNRv(end+1,1)  = Psnr;
                    SSIMv(end+1,1)  = Ssim_local;
                    IterV(end+1,1)  = it;

                    fprintf('  - %s | %s | %s | PSNR=%.2f | SSIM=%.4f | it=%g\n', ...
                        sampleStem, shapeName, maskStem, Psnr, Ssim_local, it);
                end
            end
        end
    end

    T_mask = table(Mode, Ltv, Sample, Shape, MaskID, PSNRv, SSIMv, IterV, ...
        'VariableNames', {'mode','lambda_tv','sample','shape','maskid','psnr','ssim','it'});

    % overall best：跨所有 case
    overallMeanPSNR = nan(numel(lambdaTvList),1);
    overallMeanSSIM = nan(numel(lambdaTvList),1);
    for li = 1:numel(lambdaTvList)
        sel = abs(T_mask.lambda_tv - lambdaTvList(li))<1e-18;
        overallMeanPSNR(li) = mean(T_mask.psnr(sel), 'omitnan');
        overallMeanSSIM(li) = mean(T_mask.ssim(sel), 'omitnan');
    end
    [~, idxBestOverall] = max(overallMeanPSNR);
    bestLtvOverall_mask = lambdaTvList(idxBestOverall);

    % 按 shape 分别找 best lambda_tv（可选但常用）
    uniqueShapes = unique(T_mask.shape);
    bestLtvPerShape = nan(numel(uniqueShapes),1);
    for si = 1:numel(uniqueShapes)
        sh = uniqueShapes{si};
        meanPSNR_shape = nan(numel(lambdaTvList),1);
        meanSSIM_shape = nan(numel(lambdaTvList),1);
        for li = 1:numel(lambdaTvList)
            sel = abs(T_mask.lambda_tv - lambdaTvList(li))<1e-18 & strcmp(T_mask.shape, sh);
            meanPSNR_shape(li) = mean(T_mask.psnr(sel), 'omitnan');
            meanSSIM_shape(li) = mean(T_mask.ssim(sel), 'omitnan');
        end
        [~, idx] = max(meanPSNR_shape);
        candidates = find(meanPSNR_shape == meanPSNR_shape(idx));
        if numel(candidates) > 1
            [~, kk] = max(meanSSIM_shape(candidates));
            idx = candidates(kk);
        end
        bestLtvPerShape(si) = lambdaTvList(idx);
    end

    save(fullfile(outMask, 'summary_mask.mat'), ...
        'T_mask','lambdaTvList','overallMeanPSNR','overallMeanSSIM','bestLtvOverall_mask', ...
        'uniqueShapes','bestLtvPerShape','lambda_nuc');

    writetable(T_mask, fullfile(outMask, 'summary_mask.csv'));

    best_mask = struct();
    best_mask.bestLtvOverall   = bestLtvOverall_mask;
    best_mask.overallMeanPSNR  = overallMeanPSNR;
    best_mask.overallMeanSSIM  = overallMeanSSIM;
    best_mask.uniqueShapes     = uniqueShapes;
    best_mask.bestLtvPerShape  = bestLtvPerShape;
    best_mask.lambda_nuc       = lambda_nuc;
    save(fullfile(outMask, 'best_mask.mat'), 'best_mask');

    fprintf('\n[MASK] ✅ 完成。Overall best lambda_tv = %.6g\n', bestLtvOverall_mask);
end

fprintf('\n✅ 全部 HPO 完成。结果根目录：\n%s\n', outBase);

%% ============================ local functions ============================
function tag = val_to_tag(v)
% 把数值转成文件夹可用的 tag（如 1e-4 -> "1em4"，0.0001 -> "1em4"，0.03 -> "0p03"）
    s = num2str(v, '%.6g');
    s = strrep(s, '.', 'p');
    s = strrep(s, '-', 'm');   % 负号（极少）
    s = strrep(s, 'e+', 'e');
    s = strrep(s, 'e', 'e');   % 保留 e
    % 把科学计数 e-4 变成 em4，避免路径里出现 "-"
    s = regexprep(s, 'e\-([0-9]+)', 'em$1');
    tag = s;
end
