%% ===============================================================
% hpo_SVT_MC.m
% 超参数寻优：对 SVT_MC 的 mu 执行网格搜索
% 同时支持两种模式：
%   (A) random 模式：随机丢失 10%~90%（noiseLevel=1..9 对应缺失10%..90%）
%   (B) mask  模式：从 maskRoot 读取遮蔽矩阵 *.mat（变量 mask，1=观测0=缺失）
%
% 依赖：
%   - SVT_MC.m（保持不变）
%   - Core_files 目录下：PSNR.m、SSIM_masked_gray.m 等
%
% 结果结构化保存（默认只存指标，不存重建图，避免 HPO 占用巨大磁盘）：
%   outBase/
%     random/
%       mu_xxx/
%         <sample>/
%            <sample>_missing_10.mat ...
%       summary_random.mat
%       summary_random.csv
%       best_random.mat
%     mask/
%       mu_xxx/
%         <sample>/<shape>/
%            <sample>_<shape>_<maskStem>.mat ...
%       summary_mask.mat
%       summary_mask.csv
%       best_mask.mat
%
% ===============================================================

clear; clc; close all;

%% ------------------ 路径：按需修改 ------------------
addpath('../Core_files');       % PSNR.m / SSIM_masked_gray.m 等
% addpath('...SVT_MC.m所在目录...'); % 若 SVT_MC.m 不在当前路径

imgRoot  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\核范数矩阵本身稀疏正则约束模型\image_data';
maskRoot = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\核范数矩阵本身稀疏正则约束模型\MASK';

outBase  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\核范数矩阵本身稀疏正则约束模型\HPO_SVT0.001-0.01';
if ~exist(outBase,'dir'), mkdir(outBase); end

outRandom = fullfile(outBase, 'random');
outMask   = fullfile(outBase, 'mask');
if ~exist(outRandom,'dir'), mkdir(outRandom); end
if ~exist(outMask,'dir'), mkdir(outMask); end

%% ------------------ HPO 配置 ------------------
% mu 网格：你可以按需增减/加密
muList = 0.001:0.001:0.01;

maxIter = 300;
eps     = 1e-4;

% 模式开关：true/false
runRandomMode = true;
runMaskMode   = true;

% 是否保存每次的重建图像 Xrecover（HPO 通常不建议开；若要开则磁盘会爆炸）
saveRecon = false;

%% ------------------ 扫描图像 ------------------
imgInfo = dir(fullfile(imgRoot, '*.tif'));
assert(~isempty(imgInfo), '图像目录下未找到任何 .tif：%s', imgRoot);

% 读图并做一个简单缓存（仅用于 random 模式保证每个 mu 对应同一组随机掩码）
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
%  (A) RANDOM MODE：随机缺失 10%~90% 的 HPO
%      noiseLevel = 1..9  <-> 缺失率 = 10%..90%
% ======================================================================
if runRandomMode
    fprintf('\n==================== HPO: RANDOM MODE ====================\n');

    noiseLevels = 1:9;
    missingPctList = noiseLevels * 10; % 10..90

    % 记录到表：每行 = (mu, sample, missingPct) 的一次实验
    Mode   = {};
    Mu     = [];
    Sample = {};
    Setting1 = [];      % missingPct
    PSNRv  = [];
    SSIMv  = [];
    IterV  = [];

    for mi = 1:numel(muList)
        mu = muList(mi);
        muTag = mu_to_tag(mu);
        muDir = fullfile(outRandom, ['mu_' muTag]);
        if ~exist(muDir,'dir'), mkdir(muDir); end

        fprintf('\n---- [RANDOM] mu = %.6g (%d/%d) ----\n', mu, mi, numel(muList));

        for pi = 1:numel(imgInfo)
            imgName = imgInfo(pi).name;
            sampleStem = imgName(1:end-4);

            % sample 子目录（按样本）
            sampleDir = fullfile(muDir, sampleStem);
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

                M = Xfull .* Omega;

                saveName = sprintf('%s_missing_%d.mat', sampleStem, missingPct);
                savePath = fullfile(sampleDir, saveName);

                if exist(savePath,'file')
                    % 若已存在也把指标读出来（便于汇总）；没有的话就跳过读取
                    S = load(savePath);
                    Psnr = S.Psnr;
                    Ssim_local = S.Ssim_local;
                    it = S.it;
                else
                    [Xrecover, it] = SVT_MC(M, Omega, mu, maxIter, eps);
                    Xrecover = max(min(Xrecover,255),0);

                    % 仅缺失区评估（直接用 ~Omega）
                    Psnr       = PSNR(Xfull, Xrecover, ~Omega);
                    Ssim_local = SSIM_masked_gray(Xfull, Xrecover, ~Omega);

                    % 保存（默认不存 Xrecover，避免 HPO 写爆硬盘）
                    if saveRecon
                        save(savePath, 'Xrecover','Psnr','Ssim_local','mu','maxIter','eps','it', ...
                                       'missingPct','noiseLevel','imgName');
                    else
                        save(savePath, 'Psnr','Ssim_local','mu','maxIter','eps','it', ...
                                       'missingPct','noiseLevel','imgName');
                    end
                end

                % 记录到汇总表
                Mode{end+1,1}   = 'random';
                Mu(end+1,1)     = mu;
                Sample{end+1,1} = sampleStem;
                Setting1(end+1,1) = missingPct;
                PSNRv(end+1,1)  = Psnr;
                SSIMv(end+1,1)  = Ssim_local;
                IterV(end+1,1)  = it;

                fprintf('  - %s | miss=%d%% | PSNR=%.2f | SSIM=%.4f | it=%d\n', ...
                        sampleStem, missingPct, Psnr, Ssim_local, it);
            end
        end
    end

    % 生成 summary（表格 + best mu）
    T_random = table(Mode, Mu, Sample, Setting1, PSNRv, SSIMv, IterV, ...
                     'VariableNames', {'mode','mu','sample','missingPct','psnr','ssim','it'});

    % 每个 missingPct 下对 mu 取均值
    uniqueMissing = unique(T_random.missingPct);
    meanPSNR = nan(numel(muList), numel(uniqueMissing));
    meanSSIM = nan(numel(muList), numel(uniqueMissing));

    for mi = 1:numel(muList)
        for j = 1:numel(uniqueMissing)
            sel = (abs(T_random.mu - muList(mi))<1e-12) & (T_random.missingPct == uniqueMissing(j));
            meanPSNR(mi,j) = mean(T_random.psnr(sel));
            meanSSIM(mi,j) = mean(T_random.ssim(sel));
        end
    end

    % best mu：按 meanPSNR 最大；若并列则按 meanSSIM 最大
    bestMuPerMissing = nan(numel(uniqueMissing),1);
    for j = 1:numel(uniqueMissing)
        [~, idxMax] = max(meanPSNR(:,j));
        % 并列处理（极少见）
        candidates = find(meanPSNR(:,j) == meanPSNR(idxMax,j));
        if numel(candidates) > 1
            [~, kk] = max(meanSSIM(candidates,j));
            idxMax = candidates(kk);
        end
        bestMuPerMissing(j) = muList(idxMax);
    end

    % overall best：跨所有 missingPct 与样本，取 mean PSNR 最大
    overallMeanPSNR = nan(numel(muList),1);
    overallMeanSSIM = nan(numel(muList),1);
    for mi = 1:numel(muList)
        sel = abs(T_random.mu - muList(mi))<1e-12;
        overallMeanPSNR(mi) = mean(T_random.psnr(sel));
        overallMeanSSIM(mi) = mean(T_random.ssim(sel));
    end
    [~, idxBestOverall] = max(overallMeanPSNR);
    bestMuOverall_random = muList(idxBestOverall);

    % 保存 summary
    save(fullfile(outRandom, 'summary_random.mat'), ...
         'T_random','muList','uniqueMissing','meanPSNR','meanSSIM', ...
         'bestMuPerMissing','overallMeanPSNR','overallMeanSSIM','bestMuOverall_random');

    writetable(T_random, fullfile(outRandom, 'summary_random.csv'));

    best_random = struct();
    best_random.bestMuPerMissing = bestMuPerMissing;
    best_random.uniqueMissing    = uniqueMissing;
    best_random.bestMuOverall    = bestMuOverall_random;
    best_random.overallMeanPSNR  = overallMeanPSNR;
    best_random.overallMeanSSIM  = overallMeanSSIM;
    save(fullfile(outRandom, 'best_random.mat'), 'best_random');

    fprintf('\n[RANDOM] ✅ 完成。Overall best mu = %.6g\n', bestMuOverall_random);
end

%% ======================================================================
%  (B) MASK MODE：读取 maskRoot 的 HPO
% ======================================================================
if runMaskMode
    fprintf('\n===================== HPO: MASK MODE =====================\n');

    shapeDirsAll = dir(maskRoot);
    isShapeDir   = [shapeDirsAll.isdir] & ~ismember({shapeDirsAll.name},{'.','..'});
    shapeDirs    = shapeDirsAll(isShapeDir);
    assert(~isempty(shapeDirs), '掩码根目录下未找到任何形状子文件夹：%s', maskRoot);

    % 记录到表：每行 = (mu, sample, shape, maskFile) 的一次实验
    Mode   = {};
    Mu     = [];
    Sample = {};
    Shape  = {};
    MaskID = {};
    PSNRv  = [];
    SSIMv  = [];
    IterV  = [];

    for mi = 1:numel(muList)
        mu = muList(mi);
        muTag = mu_to_tag(mu);
        muDir = fullfile(outMask, ['mu_' muTag]);
        if ~exist(muDir,'dir'), mkdir(muDir); end

        fprintf('\n---- [MASK] mu = %.6g (%d/%d) ----\n', mu, mi, numel(muList));

        for pi = 1:numel(imgInfo)
            imgName = imgInfo(pi).name;
            imgPath = fullfile(imgRoot, imgName);

            I = imread(imgPath);
            if ndims(I)==3, I = rgb2gray(I); end
            Xfull = double(I);
            [H,W] = size(Xfull);

            sampleStem = imgName(1:end-4);

            % 样本输出目录
            sampleOut = fullfile(muDir, sampleStem);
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

                        M = Xfull .* Omega;

                        [Xrecover, it] = SVT_MC(M, Omega, mu, maxIter, eps);
                        Xrecover = max(min(Xrecover,255),0);

                        Psnr       = PSNR(Xfull, Xrecover, ~Omega);
                        Ssim_local = SSIM_masked_gray(Xfull, Xrecover, ~Omega);

                        if saveRecon
                            save(savePath, 'Xrecover','Psnr','Ssim_local','mu','maxIter','eps','it', ...
                                           'imgName','shapeName','matName');
                        else
                            save(savePath, 'Psnr','Ssim_local','mu','maxIter','eps','it', ...
                                           'imgName','shapeName','matName');
                        end
                    end

                    Mode{end+1,1}   = 'mask';
                    Mu(end+1,1)     = mu;
                    Sample{end+1,1} = sampleStem;
                    Shape{end+1,1}  = shapeName;
                    MaskID{end+1,1} = maskStem;
                    PSNRv(end+1,1)  = Psnr;
                    SSIMv(end+1,1)  = Ssim_local;
                    IterV(end+1,1)  = it;

                    fprintf('  - %s | %s | %s | PSNR=%.2f | SSIM=%.4f | it=%d\n', ...
                            sampleStem, shapeName, maskStem, Psnr, Ssim_local, it);
                end
            end
        end
    end

    T_mask = table(Mode, Mu, Sample, Shape, MaskID, PSNRv, SSIMv, IterV, ...
                   'VariableNames', {'mode','mu','sample','shape','maskid','psnr','ssim','it'});

    % overall best：跨所有 case
    overallMeanPSNR = nan(numel(muList),1);
    overallMeanSSIM = nan(numel(muList),1);
    for mi = 1:numel(muList)
        sel = abs(T_mask.mu - muList(mi))<1e-12;
        overallMeanPSNR(mi) = mean(T_mask.psnr(sel));
        overallMeanSSIM(mi) = mean(T_mask.ssim(sel));
    end
    [~, idxBestOverall] = max(overallMeanPSNR);
    bestMuOverall_mask = muList(idxBestOverall);

    % 可选：按 shape 分别找 best mu
    uniqueShapes = unique(T_mask.shape);
    bestMuPerShape = nan(numel(uniqueShapes),1);
    for si = 1:numel(uniqueShapes)
        sh = uniqueShapes{si};
        meanPSNR_shape = nan(numel(muList),1);
        meanSSIM_shape = nan(numel(muList),1);
        for mi = 1:numel(muList)
            sel = abs(T_mask.mu - muList(mi))<1e-12 & strcmp(T_mask.shape, sh);
            meanPSNR_shape(mi) = mean(T_mask.psnr(sel));
            meanSSIM_shape(mi) = mean(T_mask.ssim(sel));
        end
        [~, idx] = max(meanPSNR_shape);
        candidates = find(meanPSNR_shape == meanPSNR_shape(idx));
        if numel(candidates) > 1
            [~, kk] = max(meanSSIM_shape(candidates));
            idx = candidates(kk);
        end
        bestMuPerShape(si) = muList(idx);
    end

    save(fullfile(outMask, 'summary_mask.mat'), ...
         'T_mask','muList','overallMeanPSNR','overallMeanSSIM','bestMuOverall_mask', ...
         'uniqueShapes','bestMuPerShape');

    writetable(T_mask, fullfile(outMask, 'summary_mask.csv'));

    best_mask = struct();
    best_mask.bestMuOverall  = bestMuOverall_mask;
    best_mask.overallMeanPSNR = overallMeanPSNR;
    best_mask.overallMeanSSIM = overallMeanSSIM;
    best_mask.uniqueShapes   = uniqueShapes;
    best_mask.bestMuPerShape = bestMuPerShape;
    save(fullfile(outMask, 'best_mask.mat'), 'best_mask');

    fprintf('\n[MASK] ✅ 完成。Overall best mu = %.6g\n', bestMuOverall_mask);
end

fprintf('\n✅ 全部 HPO 完成。结果根目录：\n%s\n', outBase);

%% ============================ local functions ============================
function tag = mu_to_tag(mu)
% 把 mu 转成文件夹可用的 tag（如 0.1 -> "0p1"，0.03 -> "0p03"）
    s = num2str(mu, '%.6g');
    s = strrep(s, '.', 'p');
    s = strrep(s, '-', 'm');
    tag = s;
end
