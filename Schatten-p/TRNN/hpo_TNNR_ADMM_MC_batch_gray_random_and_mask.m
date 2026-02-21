%% ===============================================================
% hpo_TNNR_ADMM_MC_batch_gray_random_and_mask.m
%
% 超参数寻优（HPO）：TNNR-ADMM 矩阵补全（灰度）
% 参照：hpo_LRTV_HardProj_lambdaTV.m 的组织与落盘结构
%
% 支持两种缺失形式：
%   (A) random : noiseLevel=1..9 -> 缺失10%..90%（与 SVT/Sp/IRNN 一致）
%   (B) mask   : 从 maskRoot/形状子文件夹/*.mat 读取结构化掩码（变量 mask，1=观测0=缺失）
%
% TNNR_ADMM 调用接口（示例）：
%   beta = 1; rank_r = 1;
%   Xrec01 = TNNR_ADMM(mask_image, mask, beta, rank_r, maxIter, tol);
%
% 重要约定：
%   - 算法在归一化域 [0,1] 上运行：0..255 -> min-max 归一化 -> 补全 -> 映射回 0..255
%   - 指标仅在缺失区（missing=~mask）计算：Core_files/PSNR.m、Core_files/SSIM_masked_gray.m
%
% 输出结构（默认只存指标，避免 HPO 占用巨大磁盘）：
%   outBase/
%     random/
%       <paramTag>/
%         <sample>/
%           <sample>_missing_10.mat ...
%       summary_random.csv / summary_random.mat / best_random.mat
%     mask/
%       <paramTag>/
%         <sample>/<shape>/
%           <sample>_TNNR_<shape>_<maskStem>.mat ...
%       summary_mask.csv / summary_mask.mat / best_mask.mat
%% ===============================================================

clear; clc; close all;

%% ------------------ 1) 路径：工程根递归加入 + 强制 Core_files 优先 ------------------
thisFile = mfilename('fullpath');
[thisDir,~,~] = fileparts(thisFile);

addpath(genpath(thisDir));                 % TNNR_ADMM / Core_files / 其它依赖

coreDir = fullfile(thisDir, 'Core_files'); % 强制 Core_files 优先（避免 PSNR shadow）
if exist(coreDir,'dir')
    addpath(coreDir, '-begin');
end
clear PSNR SSIM_masked_gray;
rehash;

% 可选自检：
% which PSNR -all
% which SSIM_masked_gray -all
% which TNNR_ADMM -all

%% ------------------ 2) 数据路径（按需修改） ------------------
imgRoot  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\Schatten-p\TRNN\image_data';
maskRoot = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\Schatten-p\TRNN\MASK';
outBase  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\Schatten-p\TRNN\out_hpo_r=1_betasearch';

ensure_dir(outBase);

%% ------------------ 3) 运行模式：'random' / 'mask' / 'both' ------------------
runMode = 'both';

%% ------------------ 4) 扫描图像与掩码形状 ------------------
imgInfo = dir(fullfile(imgRoot, '*.tif'));
assert(~isempty(imgInfo), '图像目录下未找到任何 .tif：%s', imgRoot);

hasMaskMode = exist(maskRoot,'dir')==7;
shapeDirs = [];
if hasMaskMode
    shapeDirsAll = dir(maskRoot);
    isShapeDir   = [shapeDirsAll.isdir] & ~ismember({shapeDirsAll.name},{'.','..'});
    shapeDirs    = shapeDirsAll(isShapeDir);
end

%% ------------------ 5) random 缺失设置（与 SVT/Sp/IRNN 一致） ------------------
noiseLevels    = 1:9;                 % 1..9 -> 缺失10..90
missingPctList = noiseLevels * 10;
rngSeed = 2017;

%% ------------------ 6) TNNR-ADMM 超参网格（按需修改） ------------------
% 建议：先粗搜，再缩小范围加密
% betaList  = [0.1 0.3 0.5 1 2 5];   % 罚参数/权重（示例）
% rankList  = [1 2 3 5 8 10];        % 截断秩 r（整数，示例）
betaList  = [0.1 0.2 0.3 0.4 0.5 0.6 0.7 0.8 0.9 1];   % 罚参数/权重（示例）
rankList  = [1];        % 截断秩 r（整数，示例）

% 迭代/停止（固定，不纳入 HPO 的话就保持一致）
maxIter = 1000;
tol     = 1e-4;

% 是否保存重建图（HPO 建议 false）
saveRecon = false;

%% ------------------ 7) 预读缓存（保证 random 模式不同超参用同一套 mask） ------------------
useCacheImages = true;

Imgs = struct([]);
if useCacheImages
    fprintf('Caching images (gray) ...\n');
    for pi = 1:numel(imgInfo)
        imgName = imgInfo(pi).name;
        I = imread(fullfile(imgRoot, imgName));
        if ndims(I)==3, I = rgb2gray(I); end
        Xfull0 = double(I);              % 0..255
        [H,W] = size(Xfull0);

        % min-max 归一化到 [0,1]
        xm = min(Xfull0(:));
        Xshift = Xfull0 - xm;
        s = max(Xshift(:));
        if s > 0
            Xfull01 = Xshift / s;
        else
            Xfull01 = zeros(size(Xfull0));
        end

        % 每张图固定 random 基底：rngSeed + pi，保证跨超参一致
        rng(rngSeed + pi);
        ind0 = randi(10, H, W) - 1;      % 0..9

        Imgs(pi).imgName    = imgName;
        Imgs(pi).sampleStem = imgName(1:end-4);
        Imgs(pi).H = H; Imgs(pi).W = W;
        Imgs(pi).Xfull0  = Xfull0;
        Imgs(pi).Xfull01 = Xfull01;
        Imgs(pi).xm = xm;
        Imgs(pi).s  = s;
        Imgs(pi).ind0 = ind0;
    end
end

%% ===============================================================
% 8) HPO 主循环：beta × rank_r
%% ===============================================================
for bi = 1:numel(betaList)
for ri = 1:numel(rankList)

    beta   = betaList(bi);
    rank_r = rankList(ri);

    paramTag = sprintf('TNNR_beta_%s_r_%s', val_to_tag(beta), val_to_tag(rank_r));

    fprintf('\n============================================================\n');
    fprintf('>>> PARAM: %s\n', paramTag);
    fprintf('============================================================\n');

    %% ======================== A) RANDOM MODE ========================
    if strcmpi(runMode,'random') || strcmpi(runMode,'both')
        outRoot = fullfile(outBase, 'random', paramTag);
        ensure_dir(outRoot);

        % summary 缓存
        Mode   = {}; Beta = []; RankR = [];
        Sample = {}; MissingPct = []; SampRate = [];
        PSNRv  = []; SSIMv = []; TimeV = []; IterV = [];

        for pi = 1:numel(imgInfo)
            % 取图像（缓存 or 现读）
            if useCacheImages
                Xfull0  = Imgs(pi).Xfull0;
                Xfull01 = Imgs(pi).Xfull01;
                xm      = Imgs(pi).xm;
                s       = Imgs(pi).s;
                ind0    = Imgs(pi).ind0;
                H       = Imgs(pi).H;
                W       = Imgs(pi).W;
                imgName = Imgs(pi).imgName;
                sampleStem = Imgs(pi).sampleStem;
            else
                imgName = imgInfo(pi).name;
                I = imread(fullfile(imgRoot, imgName));
                if ndims(I)==3, I = rgb2gray(I); end
                Xfull0 = double(I);
                [H,W] = size(Xfull0);
                xm = min(Xfull0(:));
                Xshift = Xfull0 - xm;
                s = max(Xshift(:));
                if s>0, Xfull01 = Xshift/s; else, Xfull01=zeros(size(Xfull0)); end
                rng(rngSeed + pi);
                ind0 = randi(10, H, W) - 1;
                sampleStem = imgName(1:end-4);
            end

            sampleDir = fullfile(outRoot, sampleStem);
            ensure_dir(sampleDir);

            for ni = 1:numel(noiseLevels)
                noiseLevel = noiseLevels(ni);
                missingPct = missingPctList(ni);

                % noiseLevel=1 -> 缺失10%（thr=9, 观测90%）
                thr   = 10 - noiseLevel;      % 9..1
                Omega = logical(ind0 < thr);  % 1=观测, 0=缺失
                missing = ~Omega;             % 1=缺失(评估区)
                samp_rate = nnz(Omega)/numel(Omega);

                saveName = sprintf('%s_missing_%d.mat', sampleStem, missingPct);
                savePath = fullfile(sampleDir, saveName);

                if exist(savePath,'file')
                    S = load(savePath);
                    Psnr = S.Psnr; Ssim_local = S.Ssim_local; timeSec = S.timeSec;
                    it = getfield_safe(S,'it',NaN);
                else
                    try
                        mask_image = Xfull01 .* Omega;  % 输入归一化域 [0,1]
                        tic;
                        Xrec01 = TNNR_ADMM(mask_image, Omega, beta, rank_r, maxIter, tol);
                        timeSec = toc;

                        % 保险裁剪
                        Xrec01 = max(min(Xrec01,1),0);

                        % 映射回 0..255
                        Xrecover = Xrec01 * s + xm;
                        Xrecover = max(min(Xrecover,255),0);

                        % 缺失区指标（强制用 Core_files 版本）
                        Psnr       = PSNR(Xfull0, Xrecover, missing);
                        Ssim_local = SSIM_masked_gray(Xfull0, Xrecover, missing);

                        % TNNR_ADMM 通常不返回迭代数，这里记录 maxIter 作为“上限”
                        it = maxIter;

                        if saveRecon
                            save(savePath, 'Xrecover','Xrec01','Psnr','Ssim_local', ...
                                'beta','rank_r','maxIter','tol', ...
                                'noiseLevel','missingPct','imgName','xm','s','samp_rate','timeSec','it');
                        else
                            save(savePath, 'Psnr','Ssim_local', ...
                                'beta','rank_r','maxIter','tol', ...
                                'noiseLevel','missingPct','imgName','xm','s','samp_rate','timeSec','it');
                        end
                    catch ME
                        warning('[RANDOM][FAIL] %s | miss=%d%% | %s', sampleStem, missingPct, ME.message);
                        Psnr = NaN; Ssim_local = NaN; timeSec = NaN; it = NaN;
                        save(savePath, 'Psnr','Ssim_local', ...
                            'beta','rank_r','maxIter','tol', ...
                            'noiseLevel','missingPct','imgName','timeSec','it','ME');
                    end
                end

                % summary 记录
                Mode{end+1,1}       = 'random';
                Beta(end+1,1)       = beta;
                RankR(end+1,1)      = rank_r;
                Sample{end+1,1}     = sampleStem;
                MissingPct(end+1,1) = missingPct;
                SampRate(end+1,1)   = samp_rate;
                PSNRv(end+1,1)      = Psnr;
                SSIMv(end+1,1)      = Ssim_local;
                TimeV(end+1,1)      = timeSec;
                IterV(end+1,1)      = it;

                fprintf('  [R] %s | miss=%d%% | beta=%.3g r=%d | PSNR=%.2f | SSIM=%.4f | t=%.3fs\n', ...
                    sampleStem, missingPct, beta, rank_r, Psnr, Ssim_local, timeSec);
            end
        end

        T_random = table(Mode,Beta,RankR,Sample,MissingPct,SampRate,PSNRv,SSIMv,TimeV,IterV, ...
            'VariableNames', {'mode','beta','rank_r','sample','missingPct','sampRate','psnr','ssim','timeSec','it'});

        save(fullfile(outRoot, 'summary_random.mat'), 'T_random', ...
            'beta','rank_r','maxIter','tol','rngSeed');

        writetable(T_random, fullfile(outRoot, 'summary_random.csv'));

        meanP = mean(T_random.psnr(~isnan(T_random.psnr)));
        bestInfo = struct('paramTag',paramTag,'beta',beta,'rank_r',rank_r,'mean_psnr',meanP);
        save(fullfile(outRoot, 'best_random.mat'), 'bestInfo');

        fprintf('  [RANDOM] mean PSNR = %.4f\n', meanP);
    end

    %% ======================== B) MASK MODE ========================
    if strcmpi(runMode,'mask') || strcmpi(runMode,'both')
        assert(hasMaskMode && ~isempty(shapeDirs), 'maskRoot 下未找到形状子文件夹：%s', maskRoot);

        outRoot = fullfile(outBase, 'mask', paramTag);
        ensure_dir(outRoot);

        % summary 缓存
        Mode   = {}; Beta = []; RankR = [];
        Sample = {}; Shape = {}; MaskFile = {};
        MissingPct = []; SampRate = []; PSNRv = []; SSIMv = []; TimeV = []; IterV = [];

        for pi = 1:numel(imgInfo)
            if useCacheImages
                Xfull0  = Imgs(pi).Xfull0;
                Xfull01 = Imgs(pi).Xfull01;
                xm      = Imgs(pi).xm;
                s       = Imgs(pi).s;
                H       = Imgs(pi).H;
                W       = Imgs(pi).W;
                imgName = Imgs(pi).imgName;
                sampleStem = Imgs(pi).sampleStem;
            else
                imgName = imgInfo(pi).name;
                I = imread(fullfile(imgRoot, imgName));
                if ndims(I)==3, I = rgb2gray(I); end
                Xfull0 = double(I);
                [H,W] = size(Xfull0);
                xm = min(Xfull0(:));
                Xshift = Xfull0 - xm;
                s = max(Xshift(:));
                if s>0, Xfull01 = Xshift/s; else, Xfull01=zeros(size(Xfull0)); end
                sampleStem = imgName(1:end-4);
            end

            sampleOut = fullfile(outRoot, sampleStem);
            ensure_dir(sampleOut);

            for si = 1:numel(shapeDirs)
                shapeName = shapeDirs(si).name;
                shapePath = fullfile(maskRoot, shapeName);

                mats = dir(fullfile(shapePath, '*.mat'));
                if isempty(mats)
                    warning('shape 无 .mat：%s（跳过）', shapePath);
                    continue;
                end

                shapeOut = fullfile(sampleOut, shapeName);
                ensure_dir(shapeOut);

                for ki = 1:numel(mats)
                    matName = mats(ki).name;
                    matPath = fullfile(mats(ki).folder, matName);

                    S = load(matPath);
                    if ~isfield(S,'mask')
                        warning('[skip] %s 缺少变量 mask', matPath);
                        continue;
                    end

                    % 约定：mask=1 观测，mask=0 缺失（更鲁棒：非零都视为观测）
                    Omega = logical(S.mask ~= 0);
                    if ~isequal(size(Omega), [H, W])
                        warning('[skip] %s mask尺寸不一致', matPath);
                        continue;
                    end

                    missing = ~Omega;
                    den = nnz(missing);
                    if den == 0
                        warning('[skip] %s 缺失区为空（mask可能全1或约定反了）', matPath);
                        continue;
                    end
                    missPct  = 100 * den / numel(missing);
                    sampRate = nnz(Omega) / numel(Omega);

                    maskStem = regexprep(matName, '\.mat$','');
                    saveName = sprintf('%s_TNNR_%s_%s.mat', sampleStem, shapeName, maskStem);
                    savePath = fullfile(shapeOut, saveName);

                    if exist(savePath,'file')
                        continue;
                    end

                    try
                        mask_image = Xfull01 .* Omega;
                        tic;
                        Xrec01 = TNNR_ADMM(mask_image, Omega, beta, rank_r, maxIter, tol);
                        timeSec = toc;

                        Xrec01 = max(min(Xrec01,1),0);

                        Xrecover = Xrec01 * s + xm;
                        Xrecover = max(min(Xrecover,255),0);

                        Psnr       = PSNR(Xfull0, Xrecover, missing);
                        Ssim_local = SSIM_masked_gray(Xfull0, Xrecover, missing);

                        it = maxIter;

                        if saveRecon
                            save(savePath, 'Xrecover','Xrec01','Psnr','Ssim_local', ...
                                'beta','rank_r','maxIter','tol', ...
                                'imgName','shapeName','matName','missPct','sampRate','xm','s','timeSec','it');
                        else
                            save(savePath, 'Psnr','Ssim_local', ...
                                'beta','rank_r','maxIter','tol', ...
                                'imgName','shapeName','matName','missPct','sampRate','xm','s','timeSec','it');
                        end

                        Mode{end+1,1}       = 'mask';
                        Beta(end+1,1)       = beta;
                        RankR(end+1,1)      = rank_r;
                        Sample{end+1,1}     = sampleStem;
                        Shape{end+1,1}      = shapeName;
                        MaskFile{end+1,1}   = matName;
                        MissingPct(end+1,1) = missPct;
                        SampRate(end+1,1)   = sampRate;
                        PSNRv(end+1,1)      = Psnr;
                        SSIMv(end+1,1)      = Ssim_local;
                        TimeV(end+1,1)      = timeSec;
                        IterV(end+1,1)      = it;

                        fprintf('  [M] %s | %s | %s | beta=%.3g r=%d | PSNR=%.2f | SSIM=%.4f | t=%.3fs\n', ...
                            sampleStem, shapeName, maskStem, beta, rank_r, Psnr, Ssim_local, timeSec);

                    catch ME
                        warning('[MASK][FAIL] %s | %s | %s | %s', sampleStem, shapeName, maskStem, ME.message);
                        Psnr = NaN; Ssim_local = NaN; timeSec = NaN; it = NaN;

                        save(savePath, 'Psnr','Ssim_local', ...
                            'beta','rank_r','maxIter','tol', ...
                            'imgName','shapeName','matName','timeSec','it','ME');
                    end
                end
            end
        end

        T_mask = table(Mode,Beta,RankR,Sample,Shape,MaskFile,MissingPct,SampRate,PSNRv,SSIMv,TimeV,IterV, ...
            'VariableNames', {'mode','beta','rank_r','sample','shape','maskFile','missingPct','sampRate','psnr','ssim','timeSec','it'});

        save(fullfile(outRoot, 'summary_mask.mat'), 'T_mask', ...
            'beta','rank_r','maxIter','tol');

        writetable(T_mask, fullfile(outRoot, 'summary_mask.csv'));

        meanP = mean(T_mask.psnr(~isnan(T_mask.psnr)));
        bestInfo = struct('paramTag',paramTag,'beta',beta,'rank_r',rank_r,'mean_psnr',meanP);
        save(fullfile(outRoot, 'best_mask.mat'), 'bestInfo');

        fprintf('  [MASK] mean PSNR = %.4f\n', meanP);
    end

end
end

fprintf('\n✅ HPO 完成：%s\n', outBase);

%% ============================ local functions ============================
function ensure_dir(p)
    if ~exist(p,'dir'), mkdir(p); end
end

function tag = val_to_tag(v)
% 把数值转成文件夹 tag（如 1e-5 -> "1em5"，0.03 -> "0p03"）
    if isnan(v), tag = 'NaN'; return; end
    s = num2str(v, '%.6g');
    s = strrep(s, '.', 'p');
    s = strrep(s, '-', 'm');
    s = strrep(s, 'e+', 'e');
    s = regexprep(s, 'e\-([0-9]+)', 'em$1'); % e-4 -> em4
    tag = s;
end

function v = getfield_safe(S, name, defaultVal)
    if isfield(S, name), v = S.(name); else, v = defaultVal; end
end
