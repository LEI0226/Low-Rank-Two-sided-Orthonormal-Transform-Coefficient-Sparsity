%% ===============================================================
% hpo_Sp_lp_new_gamma_p1_p2.m
%
% 超参数寻优：对 Sp-lp-new（Schatten-p1 + l_p2）执行网格/列表搜索
% 同时支持两种模式：
%   (A) random 模式：随机丢失 10%~90%（noiseLevel=1..9 对应缺失10%..90%）
%   (B) mask  模式：从 maskRoot 读取遮蔽矩阵 *.mat（变量 mask，1=观测0=缺失）
%
% 模型（Sp-lp-new, KAIS 2015）：
%   Xrecover = Sp_lp_new(mask_image, mask, gamma, p1, p2, maxIter, tol)
%     - mask_image: 采样图像（缺失处为 0），通常 mask_image = Xnorm .* mask
%     - mask      : 1=观测, 0=缺失（logical 或 0/1 double）
%
% 指标：仅缺失区（在原灰度域 0..255 上）
%   PSNR(Xgt, Xrecover, missingMask)
%   SSIM_masked_gray(Xgt, Xrecover, missingMask)
%
% 【归一化/反归一化（按作者 demo）】
%   xm = min(Xgt(:)); Io = Xgt - xm; s = max(Io(:));
%   Xnorm = Io/s (若 s==0 则全零)
%   Sp-lp-new 在 Xnorm 上运行，输出 Xrec_norm
%   反归一化：Xrecover = Xrec_norm*s + xm
%   用 Xrecover 计算 PSNR/SSIM（仅缺失区）
%
% 结果结构化保存（默认只存指标，不存重建图，避免 HPO 占用巨大磁盘）：
%   outBase/
%     random/
%       g_xxx_p1_xxx_p2_xxx_it_xxx/
%         <sample>/
%            <sample>_missing_10.mat ...
%       summary_random.mat
%       summary_random.csv
%     mask/
%       g_xxx_p1_xxx_p2_xxx_it_xxx/
%         <sample>/<shape>/
%            <sample>_<shape>_<maskStem>.mat ...
%       summary_mask.mat
%       summary_mask.csv
%
% ===============================================================

clear; clc; close all;

%% ------------------ 路径：按需修改 ------------------
addpath('Core_files');        % PSNR.m / SSIM_masked_gray.m 等
% addpath('...Sp_lp_new.m所在目录...'); % 若 Sp_lp_new 不在当前路径，请自行 addpath

imgRoot  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\Schatten-p\Sp_lp_new\image_data';
maskRoot = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\Schatten-p\Sp_lp_new\MASK';

outBase  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\Schatten-p\Sp_lp_new\Sp_lp_new_HPO_gamma_p1_p2';
if ~exist(outBase,'dir'), mkdir(outBase); end

outRandom = fullfile(outBase, 'random');
outMask   = fullfile(outBase, 'mask');
if ~exist(outRandom,'dir'), mkdir(outRandom); end
if ~exist(outMask,'dir'), mkdir(outMask); end

%% ------------------ HPO 配置 ------------------
tol = 1e-4;

% 需要寻优的超参数：gamma / p1 / p2 / maxIter
gammaList   = [1];                      % 例：[0.03 0.1 0.3 1 3 10]
p1List      = [0.1,0.3,0.5];                    % Schatten-p 的 p1
p2List      = [0.2,0.4,0.6,0.8,0.9];                    % lp 的 p2
maxIterList = [300];   % 例如：[300 400 500 1000]

gammaList   = unique(gammaList,'sorted');
p1List      = unique(p1List,'sorted');
p2List      = unique(p2List,'sorted');
maxIterList = unique(maxIterList,'sorted');

runRandomMode = true;
runMaskMode   = true;

saveRecon = false;
rngSeed   = 2017;

%% ------------------ 扫描图像 ------------------
imgInfo = dir(fullfile(imgRoot, '*.tif'));
assert(~isempty(imgInfo), '图像目录下未找到任何 .tif：%s', imgRoot);

% random 模式缓存：原图(0..255) + 归一化图(0..1) + 反归一化参数 + ind0
XgtCache    = cell(numel(imgInfo),1);
XnormCache  = cell(numel(imgInfo),1);
xminCache   = cell(numel(imgInfo),1);
scaleCache  = cell(numel(imgInfo),1);
ind0Cache   = cell(numel(imgInfo),1);

if runRandomMode
    rng(rngSeed);
    for pi = 1:numel(imgInfo)
        imgName = imgInfo(pi).name;
        I = imread(fullfile(imgRoot, imgName));
        if ndims(I)==3, I = rgb2gray(I); end

        Xgt = double(I);
        XgtCache{pi} = Xgt;

        % 0-1 归一化（按 demo）
        xm = min(Xgt(:));
        Io = Xgt - xm;
        s  = max(Io(:));
        if s > 0
            Xnorm = Io / s;
        else
            Xnorm = zeros(size(Xgt));
        end
        XnormCache{pi} = Xnorm;
        xminCache{pi}  = xm;
        scaleCache{pi} = s;

        [H,W] = size(Xgt);
        ind0Cache{pi} = uint8(randi(10, H, W) - 1); % {0..9}
    end
end

%% ======================================================================
%  (A) RANDOM MODE：noiseLevel=1..9 -> 缺失10..90
%  ✅ maxIter 外层：先跑完 it=300 的所有组合，再 it=500...
% ======================================================================
if runRandomMode
    fprintf('\n==================== HPO: RANDOM MODE (Sp-lp-new, maxIter outer) ====================\n');

    noiseLevels    = 1:9;
    missingPctList = noiseLevels * 10;

    Mode   = {};
    Gam    = [];
    P1val  = [];
    P2val  = [];
    MaxIt  = [];
    Sample = {};
    MissingPct = [];
    PSNRv  = [];
    SSIMv  = [];
    TimeV  = [];

    nI  = numel(maxIterList);
    nG  = numel(gammaList);
    nP1 = numel(p1List);
    nP2 = numel(p2List);

    for ii = 1:nI
        maxIter = maxIterList(ii);

        fprintf('\n================== [RANDOM] 开始整轮 maxIter=%d (%d/%d) ==================\n', ...
            maxIter, ii, nI);

        for gi = 1:nG
            gamma = gammaList(gi);

            for p1i = 1:nP1
                p1 = p1List(p1i);

                for p2i = 1:nP2
                    p2 = p2List(p2i);

                    gTag  = val_to_tag(gamma);
                    p1Tag = val_to_tag(p1);
                    p2Tag = val_to_tag(p2);
                    itTag = val_to_tag(maxIter);

                    gpDir = fullfile(outRandom, ['g_' gTag '_p1_' p1Tag '_p2_' p2Tag '_it_' itTag]);
                    if ~exist(gpDir,'dir'), mkdir(gpDir); end

                    fprintf('\n---- [RANDOM] it=%d | gamma=%.6g, p1=%.6g, p2=%.6g  (g %d/%d, p1 %d/%d, p2 %d/%d) ----\n', ...
                        maxIter, gamma, p1, p2, gi, nG, p1i, nP1, p2i, nP2);

                    for pi = 1:numel(imgInfo)
                        imgName = imgInfo(pi).name;
                        sampleStem = imgName(1:end-4);

                        sampleDir = fullfile(gpDir, sampleStem);
                        if ~exist(sampleDir,'dir'), mkdir(sampleDir); end

                        Xgt   = XgtCache{pi};
                        Xnorm = XnormCache{pi};
                        xm    = xminCache{pi};
                        s     = scaleCache{pi};
                        ind0  = ind0Cache{pi};

                        for ni = 1:numel(noiseLevels)
                            noiseLevel = noiseLevels(ni);
                            missingPct = missingPctList(ni);

                            thr   = 10 - noiseLevel;      % 9..1
                            Omega = logical(ind0 < thr);  % 1=观测, 0=缺失

                            mask_image = Xnorm .* Omega;

                            saveName = sprintf('%s_missing_%d.mat', sampleStem, missingPct);
                            savePath = fullfile(sampleDir, saveName);

                            if exist(savePath,'file')
                                S = load(savePath);
                                Psnr = S.Psnr;
                                Ssim_local = S.Ssim_local;
                                timeSec = S.timeSec;
                            else
                                try
                                    tic;
                                    Xrec_norm = Sp_lp_new_baseline(mask_image, Omega, gamma, p2, maxIter, tol);
                                    timeSec = toc;

                                    Xrec_norm = max(min(Xrec_norm,1),0);
                                    Xrecover  = Xrec_norm * s + xm;
                                    Xrecover  = max(min(Xrecover,255),0);

                                    Psnr       = PSNR(Xgt, Xrecover, ~Omega);
                                    Ssim_local = SSIM_masked_gray(Xgt, Xrecover, ~Omega);

                                    if saveRecon
                                        save(savePath, 'Xrecover','Psnr','Ssim_local', ...
                                            'gamma','p1','p2','maxIter','tol','timeSec', ...
                                            'missingPct','noiseLevel','imgName','xm','s');
                                    else
                                        save(savePath, 'Psnr','Ssim_local', ...
                                            'gamma','p1','p2','maxIter','tol','timeSec', ...
                                            'missingPct','noiseLevel','imgName','xm','s');
                                    end
                                catch ME
                                    warning('  [RANDOM] 失败：%s | miss=%d%% | %s', sampleStem, missingPct, ME.message);
                                    Psnr = NaN; Ssim_local = NaN; timeSec = NaN;
                                    save(savePath, 'Psnr','Ssim_local', ...
                                        'gamma','p1','p2','maxIter','tol','timeSec', ...
                                        'missingPct','noiseLevel','imgName','ME');
                                end
                            end

                            Mode{end+1,1}       = 'random';
                            Gam(end+1,1)        = gamma;
                            P1val(end+1,1)      = p1;
                            P2val(end+1,1)      = p2;
                            MaxIt(end+1,1)      = maxIter;
                            Sample{end+1,1}     = sampleStem;
                            MissingPct(end+1,1) = missingPct;
                            PSNRv(end+1,1)      = Psnr;
                            SSIMv(end+1,1)      = Ssim_local;
                            TimeV(end+1,1)      = timeSec;

                            fprintf('  - %s | it=%d | NL=%d | miss=%d%% | PSNR=%.2f | SSIM=%.4f | t=%.3fs\n', ...
                                sampleStem, maxIter, noiseLevel, missingPct, Psnr, Ssim_local, timeSec);
                        end
                    end
                end
            end
        end

        fprintf('\n================== [RANDOM] 完成整轮 maxIter=%d ==================\n', maxIter);
    end

    T_random = table(Mode, Gam, P1val, P2val, MaxIt, Sample, MissingPct, PSNRv, SSIMv, TimeV, ...
        'VariableNames', {'mode','gamma','p1','p2','maxIter','sample','missingPct','psnr','ssim','timeSec'});

    save(fullfile(outRandom, 'summary_random.mat'), ...
        'T_random','gammaList','p1List','p2List','maxIterList','tol','rngSeed');

    writetable(T_random, fullfile(outRandom, 'summary_random.csv'));
end

%% ======================================================================
%  (B) MASK MODE：读取 maskRoot 的 HPO（gamma & p1 & p2 & maxIter）
%  ✅ maxIter 外层
% ======================================================================
if runMaskMode
    fprintf('\n===================== HPO: MASK MODE (Sp-lp-new, maxIter outer) =====================\n');

    shapeDirsAll = dir(maskRoot);
    isShapeDir   = [shapeDirsAll.isdir] & ~ismember({shapeDirsAll.name},{'.','..'});
    shapeDirs    = shapeDirsAll(isShapeDir);
    assert(~isempty(shapeDirs), '掩码根目录下未找到任何形状子文件夹：%s', maskRoot);

    Mode   = {};
    Gam    = [];
    P1val  = [];
    P2val  = [];
    MaxIt  = [];
    Sample = {};
    Shape  = {};
    MaskID = {};
    MissRate = [];
    PSNRv  = [];
    SSIMv  = [];
    TimeV  = [];

    nI  = numel(maxIterList);
    nG  = numel(gammaList);
    nP1 = numel(p1List);
    nP2 = numel(p2List);

    for ii = 1:nI
        maxIter = maxIterList(ii);

        fprintf('\n================== [MASK] 开始整轮 maxIter=%d (%d/%d) ==================\n', ...
            maxIter, ii, nI);

        for gi = 1:nG
            gamma = gammaList(gi);

            for p1i = 1:nP1
                p1 = p1List(p1i);

                for p2i = 1:nP2
                    p2 = p2List(p2i);

                    gTag  = val_to_tag(gamma);
                    p1Tag = val_to_tag(p1);
                    p2Tag = val_to_tag(p2);
                    itTag = val_to_tag(maxIter);

                    gpDir = fullfile(outMask, ['g_' gTag '_p1_' p1Tag '_p2_' p2Tag '_it_' itTag]);
                    if ~exist(gpDir,'dir'), mkdir(gpDir); end

                    fprintf('\n---- [MASK] it=%d | gamma=%.6g, p1=%.6g, p2=%.6g  (g %d/%d, p1 %d/%d, p2 %d/%d) ----\n', ...
                        maxIter, gamma, p1, p2, gi, nG, p1i, nP1, p2i, nP2);

                    for pi = 1:numel(imgInfo)
                        imgName = imgInfo(pi).name;
                        imgPath = fullfile(imgRoot, imgName);

                        I = imread(imgPath);
                        if ndims(I)==3, I = rgb2gray(I); end
                        Xgt = double(I);
                        [H,W] = size(Xgt);

                        % 0-1 归一化（按 demo）
                        xm = min(Xgt(:));
                        Io = Xgt - xm;
                        s  = max(Io(:));
                        if s > 0
                            Xnorm = Io / s;
                        else
                            Xnorm = zeros(size(Xgt));
                        end

                        sampleStem = imgName(1:end-4);
                        sampleOut  = fullfile(gpDir, sampleStem);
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
                                    missRate = S.missRate;
                                    timeSec = S.timeSec;
                                else
                                    S = load(matPath);
                                    if ~isfield(S,'mask')
                                        warning('    [skip] %s 缺少变量 mask', matPath);
                                        continue;
                                    end
                                    Omega = S.mask;

                                    if ~islogical(Omega)
                                        if isnumeric(Omega) || islogical(Omega)
                                            Omega = (Omega ~= 0);
                                        else
                                            warning('    [skip] %s 的 mask 类型不可用', matPath);
                                            continue;
                                        end
                                    end

                                    if ~isequal(size(Omega), [H, W])
                                        warning('    [skip] %s 的 mask 尺寸与图像不一致', matPath);
                                        continue;
                                    end

                                    mask_image = Xnorm .* Omega;
                                    missRate   = nnz(~Omega) / numel(Omega);

                                    try
                                        tic;
                                        Xrec_norm = Sp_lp_new(mask_image, Omega, gamma, p1, p2, maxIter, tol);
                                        timeSec = toc;

                                        Xrec_norm = max(min(Xrec_norm,1),0);
                                        Xrecover  = Xrec_norm * s + xm;
                                        Xrecover  = max(min(Xrecover,255),0);

                                        Psnr       = PSNR(Xgt, Xrecover, ~Omega);
                                        Ssim_local = SSIM_masked_gray(Xgt, Xrecover, ~Omega);

                                        if saveRecon
                                            save(savePath, 'Xrecover','Psnr','Ssim_local', ...
                                                'gamma','p1','p2','maxIter','tol','timeSec','missRate', ...
                                                'imgName','shapeName','matName','xm','s');
                                        else
                                            save(savePath, 'Psnr','Ssim_local', ...
                                                'gamma','p1','p2','maxIter','tol','timeSec','missRate', ...
                                                'imgName','shapeName','matName','xm','s');
                                        end
                                    catch ME
                                        warning('  [MASK] 失败：%s | %s | %s | %s', sampleStem, shapeName, maskStem, ME.message);
                                        Psnr = NaN; Ssim_local = NaN; missRate = NaN; timeSec = NaN;
                                        save(savePath, 'Psnr','Ssim_local', ...
                                            'gamma','p1','p2','maxIter','tol','timeSec','missRate', ...
                                            'imgName','shapeName','matName','ME');
                                    end
                                end

                                Mode{end+1,1}     = 'mask';
                                Gam(end+1,1)      = gamma;
                                P1val(end+1,1)    = p1;
                                P2val(end+1,1)    = p2;
                                MaxIt(end+1,1)    = maxIter;
                                Sample{end+1,1}   = sampleStem;
                                Shape{end+1,1}    = shapeName;
                                MaskID{end+1,1}   = maskStem;
                                MissRate(end+1,1) = missRate;
                                PSNRv(end+1,1)    = Psnr;
                                SSIMv(end+1,1)    = Ssim_local;
                                TimeV(end+1,1)    = timeSec;

                                fprintf('  - %s | it=%d | %s | %s | miss=%.2f%% | PSNR=%.2f | SSIM=%.4f | t=%.3fs\n', ...
                                    sampleStem, maxIter, shapeName, maskStem, 100*missRate, Psnr, Ssim_local, timeSec);
                            end
                        end
                    end
                end
            end
        end

        fprintf('\n================== [MASK] 完成整轮 maxIter=%d ==================\n', maxIter);
    end

    T_mask = table(Mode, Gam, P1val, P2val, MaxIt, Sample, Shape, MaskID, MissRate, PSNRv, SSIMv, TimeV, ...
        'VariableNames', {'mode','gamma','p1','p2','maxIter','sample','shape','maskid','missRate','psnr','ssim','timeSec'});

    save(fullfile(outMask, 'summary_mask.mat'), ...
        'T_mask','gammaList','p1List','p2List','maxIterList','tol');

    writetable(T_mask, fullfile(outMask, 'summary_mask.csv'));
end

fprintf('\n✅ 全部 HPO 完成。结果根目录：\n%s\n', outBase);

%% ============================ local functions ============================
function tag = val_to_tag(v)
    if isnan(v), tag = 'NaN'; return; end
    s = num2str(v, '%.6g');
    s = strrep(s, '.', 'p');
    s = strrep(s, '-', 'm');
    s = strrep(s, 'e+', 'e');
    s = regexprep(s, 'e\-([0-9]+)', 'em$1');
    tag = s;
end
