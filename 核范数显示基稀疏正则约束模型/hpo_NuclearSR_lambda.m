%% ===============================================================
% hpo_NuclearSR_lambda.m
% 超参数寻优：对 Nuclear_SR_gray / admmAXB_L1_nuclear 的 lambda 执行网格/列表搜索
% 同时支持两种模式：
%   (A) random 模式：随机丢失 10%~90%（noiseLevel=1..9 对应缺失10%..90%）
%   (B) mask  模式：从 maskRoot 读取遮蔽矩阵 *.mat（变量 mask，1=观测0=缺失）
%
% 模型：
%   admmret = Nuclear_SR_gray(Xfull, Omega, lambda, beta)
%   其中 Nuclear_SR_gray 内部调用 admmAXB_L1_nuclear（你已做“核范数阈值=0.01*sigma1(Mobs)”最小修改版）
%
% 指标：
%   - Psnr（缺失区）：直接用 admmret.Psnr（如果其实现就是缺失区 PSNR）
%   - Ssim_local（缺失区）：SSIM_masked_gray(Xfull, Xrecover, missing)
%
% 依赖：
%   - ../Core_files 目录下：Nuclear_SR_gray.m、admmAXB_L1_nuclear.m、PSNR.m、SSIM_masked_gray.m 等
%   - mask .mat 中必须有 logical 变量 `mask`（大小与图像一致）
%
% 结果结构化保存（默认只存指标，不存重建图，避免 HPO 占用巨大磁盘）：
%   outBase/
%     random/
%       lam_xxx/
%         <sample>/
%            <sample>_missing_10.mat ...
%       summary_random.mat
%       summary_random.csv
%       best_random.mat
%     mask/
%       lam_xxx/
%         <sample>/<shape>/
%            <sample>_<shape>_<maskStem>.mat ...
%       summary_mask.mat
%       summary_mask.csv
%       best_mask.mat
%
% ===============================================================

clear; clc; close all;

%% ------------------ 路径：按需修改 ------------------
addpath('Core_files');  % 确保包含 Nuclear_SR_gray / SSIM_masked_gray / 等

imgRoot  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\核范数显示基稀疏正则约束模型\image_data';
maskRoot = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\核范数显示基稀疏正则约束模型\MASK';

outBase  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\核范数显示基稀疏正则约束模型\HPO_lambda';
if ~exist(outBase,'dir'), mkdir(outBase); end

outRandom = fullfile(outBase, 'random');
outMask   = fullfile(outBase, 'mask');
if ~exist(outRandom,'dir'), mkdir(outRandom); end
if ~exist(outMask,'dir'), mkdir(outMask); end

%% ------------------ HPO 配置 ------------------
% 固定 ADMM 罚参数 beta（你当前实验固定 0.001）
beta = 0.001;

% lambda 搜索网格：按你的要求
%   1-9*1e-7、1-9*1e-6、1-9*1e-5、1-9*1e-4
%lambdaList = [ (1:9)*1e-7, (1:9)*1e-6, (1:9)*1e-5, (1:9)*1e-4 ];
lambdaList =  0.1 ;
lambdaList = unique(lambdaList,'sorted');  % 去重+升序（更规范）

% 模式开关
runRandomMode = true;
runMaskMode   = true;

% 是否保存每次重建图像 Xrecover（HPO 默认不建议开；开了磁盘会爆）
saveRecon = false;

%% ------------------ 扫描图像 ------------------
imgInfo = dir(fullfile(imgRoot, '*.tif'));
assert(~isempty(imgInfo), '图像目录下未找到任何 .tif：%s', imgRoot);

% random 模式缓存：保证每个 lambda 对应同一组随机掩码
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
        ind0Cache{pi}  = uint8(randi(10, H, W) - 1); % {0..9}
    end
end

%% ======================================================================
%  (A) RANDOM MODE：随机缺失 10%~90% 的 HPO（搜索 lambda）
%      noiseLevel = 1..9  <-> 缺失率 = 10%..90%
%  注意：你已将 random 掩码规则修正为：
%      Omega = (ind0 < (10 - noiseLevel))  => 1=观测, 0=缺失
% ======================================================================
if runRandomMode
    fprintf('\n==================== HPO: RANDOM MODE (lambda) ====================\n');

    noiseLevels     = 1:9;
    missingPctList  = noiseLevels * 10; % 10..90

    % 记录到表：每行 = (lambda, sample, missingPct) 的一次实验
    Mode   = {};
    Lam    = [];
    Sample = {};
    Setting1 = [];      % missingPct
    PSNRv  = [];
    SSIMv  = [];

    for li = 1:numel(lambdaList)
        lambda = lambdaList(li);
        lamTag = val_to_tag(lambda);
        lamDir = fullfile(outRandom, ['lam_' lamTag]);
        if ~exist(lamDir,'dir'), mkdir(lamDir); end

        fprintf('\n---- [RANDOM] lambda = %.6g (%d/%d) ----\n', lambda, li, numel(lambdaList));

        for pi = 1:numel(imgInfo)
            imgName    = imgInfo(pi).name;
            sampleStem = imgName(1:end-4);

            sampleDir = fullfile(lamDir, sampleStem);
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

                saveName = sprintf('%s_missing_%d.mat', sampleStem, missingPct);
                savePath = fullfile(sampleDir, saveName);

                if exist(savePath,'file')
                    S = load(savePath);
                    Psnr       = S.Psnr;
                    Ssim_local = S.Ssim_local;
                else
                    try
                        admmret = Nuclear_SR_gray(Xfull, Omega, lambda, beta);
                        Xrecover = admmret.Xrecover;
                        Psnr     = admmret.Psnr;

                        tem_recover = max(min(Xrecover,255),0);
                        missing     = ~Omega;
                        Ssim_local  = SSIM_masked_gray(Xfull, tem_recover, missing);

                        if saveRecon
                            save(savePath, 'Xrecover','Psnr','Ssim_local', ...
                                'lambda','beta','missingPct','noiseLevel','imgName');
                        else
                            save(savePath, 'Psnr','Ssim_local', ...
                                'lambda','beta','missingPct','noiseLevel','imgName');
                        end
                    catch ME
                        warning('  [RANDOM] 失败：%s | miss=%d%% | %s', sampleStem, missingPct, ME.message);
                        Psnr = NaN; Ssim_local = NaN;
                        save(savePath, 'Psnr','Ssim_local','lambda','beta', ...
                            'missingPct','noiseLevel','imgName','ME');
                    end
                end

                Mode{end+1,1}      = 'random';
                Lam(end+1,1)       = lambda;
                Sample{end+1,1}    = sampleStem;
                Setting1(end+1,1)  = missingPct;
                PSNRv(end+1,1)     = Psnr;
                SSIMv(end+1,1)     = Ssim_local;

                fprintf('  - %s | miss=%d%% | PSNR=%.2f | SSIM=%.4f\n', ...
                        sampleStem, missingPct, Psnr, Ssim_local);
            end
        end
    end

    T_random = table(Mode, Lam, Sample, Setting1, PSNRv, SSIMv, ...
        'VariableNames', {'mode','lambda','sample','missingPct','psnr','ssim'});

    uniqueMissing = unique(T_random.missingPct);
    meanPSNR = nan(numel(lambdaList), numel(uniqueMissing));
    meanSSIM = nan(numel(lambdaList), numel(uniqueMissing));

    for li = 1:numel(lambdaList)
        for j = 1:numel(uniqueMissing)
            sel = (abs(T_random.lambda - lambdaList(li))<1e-18) & (T_random.missingPct == uniqueMissing(j));
            meanPSNR(li,j) = mean(T_random.psnr(sel), 'omitnan');
            meanSSIM(li,j) = mean(T_random.ssim(sel), 'omitnan');
        end
    end

    % best lambda per missingPct：按 meanPSNR 最大；并列按 meanSSIM
    bestLamPerMissing = nan(numel(uniqueMissing),1);
    for j = 1:numel(uniqueMissing)
        [~, idxMax] = max(meanPSNR(:,j));
        candidates = find(meanPSNR(:,j) == meanPSNR(idxMax,j));
        if numel(candidates) > 1
            [~, kk] = max(meanSSIM(candidates,j));
            idxMax = candidates(kk);
        end
        bestLamPerMissing(j) = lambdaList(idxMax);
    end

    % overall best：跨所有 missingPct 与样本，取 mean PSNR 最大
    overallMeanPSNR = nan(numel(lambdaList),1);
    overallMeanSSIM = nan(numel(lambdaList),1);
    for li = 1:numel(lambdaList)
        sel = abs(T_random.lambda - lambdaList(li))<1e-18;
        overallMeanPSNR(li) = mean(T_random.psnr(sel), 'omitnan');
        overallMeanSSIM(li) = mean(T_random.ssim(sel), 'omitnan');
    end
    [~, idxBestOverall] = max(overallMeanPSNR);
    bestLamOverall_random = lambdaList(idxBestOverall);

    save(fullfile(outRandom, 'summary_random.mat'), ...
        'T_random','lambdaList','uniqueMissing','meanPSNR','meanSSIM', ...
        'bestLamPerMissing','overallMeanPSNR','overallMeanSSIM','bestLamOverall_random','beta');

    writetable(T_random, fullfile(outRandom, 'summary_random.csv'));

    best_random = struct();
    best_random.bestLamPerMissing = bestLamPerMissing;
    best_random.uniqueMissing     = uniqueMissing;
    best_random.bestLamOverall    = bestLamOverall_random;
    best_random.overallMeanPSNR   = overallMeanPSNR;
    best_random.overallMeanSSIM   = overallMeanSSIM;
    best_random.beta              = beta;
    save(fullfile(outRandom, 'best_random.mat'), 'best_random');

    fprintf('\n[RANDOM] ✅ 完成。Overall best lambda = %.6g\n', bestLamOverall_random);
end

%% ======================================================================
%  (B) MASK MODE：读取 maskRoot 的 HPO（搜索 lambda）
% ======================================================================
if runMaskMode
    fprintf('\n===================== HPO: MASK MODE (lambda) =====================\n');

    shapeDirsAll = dir(maskRoot);
    isShapeDir   = [shapeDirsAll.isdir] & ~ismember({shapeDirsAll.name},{'.','..'});
    shapeDirs    = shapeDirsAll(isShapeDir);
    assert(~isempty(shapeDirs), '掩码根目录下未找到任何形状子文件夹：%s', maskRoot);

    % 记录到表：每行 = (lambda, sample, shape, maskFile) 的一次实验
    Mode   = {};
    Lam    = [];
    Sample = {};
    Shape  = {};
    MaskID = {};
    PSNRv  = [];
    SSIMv  = [];

    for li = 1:numel(lambdaList)
        lambda = lambdaList(li);
        lamTag = val_to_tag(lambda);
        lamDir = fullfile(outMask, ['lam_' lamTag]);
        if ~exist(lamDir,'dir'), mkdir(lamDir); end

        fprintf('\n---- [MASK] lambda = %.6g (%d/%d) ----\n', lambda, li, numel(lambdaList));

        for pi = 1:numel(imgInfo)
            imgName = imgInfo(pi).name;
            imgPath = fullfile(imgRoot, imgName);

            I = imread(imgPath);
            if ndims(I)==3, I = rgb2gray(I); end
            Xfull = double(I);
            [H,W] = size(Xfull);

            sampleStem = imgName(1:end-4);

            sampleOut = fullfile(lamDir, sampleStem);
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
                    matName  = mats(ki).name;
                    matPath  = fullfile(mats(ki).folder, matName);
                    maskStem = regexprep(matName, '\.mat$','');

                    saveName = sprintf('%s_%s_%s.mat', sampleStem, shapeName, maskStem);
                    savePath = fullfile(shapeOut, saveName);

                    if exist(savePath,'file')
                        S = load(savePath);
                        Psnr       = S.Psnr;
                        Ssim_local = S.Ssim_local;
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

                        try
                            admmret  = Nuclear_SR_gray(Xfull, Omega, lambda, beta);
                            Xrecover = admmret.Xrecover;
                            Psnr     = admmret.Psnr;

                            tem_recover = max(min(Xrecover,255),0);
                            missing     = ~Omega;
                            Ssim_local  = SSIM_masked_gray(Xfull, tem_recover, missing);

                            if saveRecon
                                save(savePath, 'Xrecover','Psnr','Ssim_local', ...
                                    'lambda','beta','imgName','shapeName','matName');
                            else
                                save(savePath, 'Psnr','Ssim_local', ...
                                    'lambda','beta','imgName','shapeName','matName');
                            end
                        catch ME
                            warning('  [MASK] 失败：%s | %s | %s | %s', sampleStem, shapeName, maskStem, ME.message);
                            Psnr = NaN; Ssim_local = NaN;
                            save(savePath, 'Psnr','Ssim_local','lambda','beta', ...
                                'imgName','shapeName','matName','ME');
                        end
                    end

                    Mode{end+1,1}   = 'mask';
                    Lam(end+1,1)    = lambda;
                    Sample{end+1,1} = sampleStem;
                    Shape{end+1,1}  = shapeName;
                    MaskID{end+1,1} = maskStem;
                    PSNRv(end+1,1)  = Psnr;
                    SSIMv(end+1,1)  = Ssim_local;

                    fprintf('  - %s | %s | %s | PSNR=%.2f | SSIM=%.4f\n', ...
                        sampleStem, shapeName, maskStem, Psnr, Ssim_local);
                end
            end
        end
    end

    T_mask = table(Mode, Lam, Sample, Shape, MaskID, PSNRv, SSIMv, ...
        'VariableNames', {'mode','lambda','sample','shape','maskid','psnr','ssim'});

    % overall best：跨所有 case
    overallMeanPSNR = nan(numel(lambdaList),1);
    overallMeanSSIM = nan(numel(lambdaList),1);
    for li = 1:numel(lambdaList)
        sel = abs(T_mask.lambda - lambdaList(li))<1e-18;
        overallMeanPSNR(li) = mean(T_mask.psnr(sel), 'omitnan');
        overallMeanSSIM(li) = mean(T_mask.ssim(sel), 'omitnan');
    end
    [~, idxBestOverall] = max(overallMeanPSNR);
    bestLamOverall_mask = lambdaList(idxBestOverall);

    % 按 shape 分别找 best lambda（可选）
    uniqueShapes = unique(T_mask.shape);
    bestLamPerShape = nan(numel(uniqueShapes),1);
    for si = 1:numel(uniqueShapes)
        sh = uniqueShapes{si};
        meanPSNR_shape = nan(numel(lambdaList),1);
        meanSSIM_shape = nan(numel(lambdaList),1);
        for li = 1:numel(lambdaList)
            sel = abs(T_mask.lambda - lambdaList(li))<1e-18 & strcmp(T_mask.shape, sh);
            meanPSNR_shape(li) = mean(T_mask.psnr(sel), 'omitnan');
            meanSSIM_shape(li) = mean(T_mask.ssim(sel), 'omitnan');
        end
        [~, idx] = max(meanPSNR_shape);
        candidates = find(meanPSNR_shape == meanPSNR_shape(idx));
        if numel(candidates) > 1
            [~, kk] = max(meanSSIM_shape(candidates));
            idx = candidates(kk);
        end
        bestLamPerShape(si) = lambdaList(idx);
    end

    save(fullfile(outMask, 'summary_mask.mat'), ...
        'T_mask','lambdaList','overallMeanPSNR','overallMeanSSIM','bestLamOverall_mask', ...
        'uniqueShapes','bestLamPerShape','beta');

    writetable(T_mask, fullfile(outMask, 'summary_mask.csv'));

    best_mask = struct();
    best_mask.bestLamOverall   = bestLamOverall_mask;
    best_mask.overallMeanPSNR  = overallMeanPSNR;
    best_mask.overallMeanSSIM  = overallMeanSSIM;
    best_mask.uniqueShapes     = uniqueShapes;
    best_mask.bestLamPerShape  = bestLamPerShape;
    best_mask.beta             = beta;
    save(fullfile(outMask, 'best_mask.mat'), 'best_mask');

    fprintf('\n[MASK] ✅ 完成。Overall best lambda = %.6g\n', bestLamOverall_mask);
end

fprintf('\n✅ 全部 HPO 完成。结果根目录：\n%s\n', outBase);

%% ============================ local functions ============================
function tag = val_to_tag(v)
% 把数值转成文件夹可用的 tag（如 1e-4 -> "1em4"，0.0001 -> "1em4"，0.03 -> "0p03"）
    s = num2str(v, '%.6g');
    s = strrep(s, '.', 'p');
    s = strrep(s, '-', 'm');   % 负号（极少）
    s = strrep(s, 'e+', 'e');
    % 把科学计数 e-4 变成 em4，避免路径里出现 "-"
    s = regexprep(s, 'e\-([0-9]+)', 'em$1');
    tag = s;
end
