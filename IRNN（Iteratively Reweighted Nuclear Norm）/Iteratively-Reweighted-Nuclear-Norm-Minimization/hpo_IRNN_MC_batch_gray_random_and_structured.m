%% ===============================================================
% hpo_IRNN_MC_batch_gray_random_and_structured.m
%
% 超参数寻优（HPO）：IRNN 矩阵补全（灰度）
% 支持两种缺失形式（与你已有两份 demo 对齐）：
%   (A) random  : noiseLevel=1..9 -> 缺失10%..90%（与 SVT/Sp 一致）
%   (B) mask    : 从 maskRoot/形状子文件夹/*.mat 读取结构化/连续损失掩码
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
%           <sample>_IRNN_<shape>_<maskStem>.mat ...
%       summary_mask.csv / summary_mask.mat / best_mask.mat
%
% 依赖（确保在路径内）：
%   IRNN.m
%   opRestriction.m
%   nonconvex_funs/*.m（lp_sg / scad_sg / logarithm_sg / mcp_sg / etp_sg）
%   Core_files/PSNR.m（第三参 missing=1 缺失区）
%   Core_files/SSIM_masked_gray.m（第三参 missing=1 缺失区）
%
% 重要：工程根目录也可能有同名 PSNR.m，会 shadow Core_files/PSNR.m
%       本脚本强制 Core_files 优先，并 clear/rehash 解决 shadow
%% ===============================================================

clear; clc; close all;

%% ------------------ 1) 路径设置：工程根递归加入 + 强制 Core_files 优先 ------------------
thisFile = mfilename('fullpath');
[thisDir,~,~] = fileparts(thisFile);

addpath(genpath(thisDir));                 % IRNN / nonconvex_funs / Core_files 等

coreDir = fullfile(thisDir, 'Core_files'); % 强制 Core_files 优先，避免 PSNR 被 shadow
if exist(coreDir,'dir')
    addpath(coreDir, '-begin');
end
clear PSNR SSIM_masked_gray;               % 关键：清缓存
rehash;

% 可选：检查命中顺序
% which PSNR -all
% which SSIM_masked_gray -all

%% ------------------ 2) 数据路径（按需修改） ------------------
imgRoot  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\IRNN（Iteratively Reweighted Nuclear Norm）\Iteratively-Reweighted-Nuclear-Norm-Minimization\image_data';
maskRoot = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\IRNN（Iteratively Reweighted Nuclear Norm）\Iteratively-Reweighted-Nuclear-Norm-Minimization\MASK';
outBase  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\IRNN（Iteratively Reweighted Nuclear Norm）\Iteratively-Reweighted-Nuclear-Norm-Minimization\out_hpo';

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

%% ------------------ 5) 随机缺失设置（与 SVT/Sp 一致） ------------------
noiseLevels    = 1:9;                 % 1..9 -> 缺失10..90
missingPctList = noiseLevels * 10;
rngSeed = 2017;

%% ------------------ 6) IRNN 超参网格（按需修改） ------------------
% 你可以只搜 gamma/lambda_rho；fun 通常固定为 'lp' 即可
funList        = {'lp'};              % {'lp','scad','logarithm','mcp','etp'}
gammaList      = [0.35];    % 例：lp 的 p 值
lambdaRhoList  = [0.5];       % λ 衰减比例
lambdaScaleList= [300,500,700,900];             % λ_Init = max(abs(M(y,2))) * lambdaScale

tol = 1e-5;                           % 传入 IRNN 的 tol（你的 IRNN.m 支持第9参）

% --- 检查 *_sg 函数是否存在（对每个 fun） ---
for fi = 1:numel(funList)
    sgName = [funList{fi} '_sg'];
    assert(exist(sgName,'file')==2, '❌ 未找到 %s.m，请检查 nonconvex_funs 是否已加入路径。', sgName);
end

%% ------------------ 7) 是否保存重建图（HPO 建议 false） ------------------
saveRecon = false;

%% ------------------ 8) 预读缓存（保证 random 模式不同超参用同一套 mask） ------------------
% 为公平比较：random 模式下每张图的 ind0 固定，与超参无关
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

        % 每张图的 random 基底：固定 rngSeed + pi，保证跨超参一致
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
else
    Imgs = [];
end

%% ------------------ 9) HPO 主循环：fun × gamma × rho × scale ------------------
for fi = 1:numel(funList)
for gi = 1:numel(gammaList)
for ri = 1:numel(lambdaRhoList)
for li = 1:numel(lambdaScaleList)

    fun         = funList{fi};
    gamma       = gammaList(gi);
    lambda_rho  = lambdaRhoList(ri);
    lambdaScale = lambdaScaleList(li);

    paramTag = sprintf('IRNN_fun_%s_g_%s_rho_%s_ls_%s', ...
        fun, val_to_tag(gamma), val_to_tag(lambda_rho), val_to_tag(lambdaScale));

    fprintf('\n============================================================\n');
    fprintf('>>> PARAM: %s\n', paramTag);
    fprintf('============================================================\n');

    %% ============== A) RANDOM MODE ==============
    if strcmpi(runMode,'random') || strcmpi(runMode,'both')
        outRoot = fullfile(outBase, 'random', paramTag);
        ensure_dir(outRoot);

        % summary 缓存
        Mode   = {}; Fun = {}; Gam = []; LamRho = []; LamScale = [];
        Sample = {}; MissingPct = []; SampRate = []; PSNRv = []; SSIMv = []; TimeV = [];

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

                % 保存（参照 SVT 风格：<sample>_missing_XX.mat）
                saveName = sprintf('%s_missing_%d.mat', sampleStem, missingPct);
                savePath = fullfile(sampleDir, saveName);

                if exist(savePath,'file')
                    S = load(savePath);
                    Psnr = S.Psnr; Ssim_local = S.Ssim_local; timeSec = S.timeSec;
                else
                    omega = find(Omega==1);
                    M = opRestriction(H*W, omega);

                    x = Xfull01(:);
                    y = M(x, 1);

                    lambda_Init = max(abs(M(y,2))) * lambdaScale;

                    tic;
                    Xrec01 = IRNN(fun, y, M, H, W, gamma, lambda_Init, lambda_rho, tol);
                    timeSec = toc;

                    Xrec01 = max(min(Xrec01,1),0);
                    Xrecover = Xrec01 * s + xm;      % 回到 0..255
                    Xrecover = max(min(Xrecover,255),0);

                    % 缺失区指标（强制用 Core_files 版本：已 -begin + clear）
                    Psnr       = PSNR(Xfull0, Xrecover, missing);
                    Ssim_local = SSIM_masked_gray(Xfull0, Xrecover, missing);

                    if saveRecon
                        save(savePath, 'Xrecover','Xrec01', 'Psnr','Ssim_local', ...
                            'fun','gamma','lambda_Init','lambda_rho','lambdaScale','tol', ...
                            'noiseLevel','missingPct','imgName','xm','s','samp_rate','timeSec');
                    else
                        save(savePath, 'Psnr','Ssim_local', ...
                            'fun','gamma','lambda_Init','lambda_rho','lambdaScale','tol', ...
                            'noiseLevel','missingPct','imgName','xm','s','samp_rate','timeSec');
                    end
                end

                % summary 记录
                Mode{end+1,1}       = 'random';
                Fun{end+1,1}        = fun;
                Gam(end+1,1)        = gamma;
                LamRho(end+1,1)     = lambda_rho;
                LamScale(end+1,1)   = lambdaScale;
                Sample{end+1,1}     = sampleStem;
                MissingPct(end+1,1) = missingPct;
                SampRate(end+1,1)   = samp_rate;
                PSNRv(end+1,1)      = Psnr;
                SSIMv(end+1,1)      = Ssim_local;
                TimeV(end+1,1)      = timeSec;
            end
        end

        T_random = table(Mode,Fun,Gam,LamRho,LamScale,Sample,MissingPct,SampRate,PSNRv,SSIMv,TimeV, ...
            'VariableNames', {'mode','fun','gamma','lambda_rho','lambdaScale','sample','missingPct','sampRate','psnr','ssim','timeSec'});

        save(fullfile(outRoot, 'summary_random.mat'), 'T_random', ...
            'fun','gamma','lambda_rho','lambdaScale','tol','rngSeed');

        writetable(T_random, fullfile(outRoot, 'summary_random.csv'));

        % best（按平均 PSNR）
        meanP = mean(T_random.psnr(~isnan(T_random.psnr)));
        bestInfo = struct('paramTag',paramTag,'fun',fun,'gamma',gamma,'lambda_rho',lambda_rho,'lambdaScale',lambdaScale,'mean_psnr',meanP);
        save(fullfile(outRoot, 'best_random.mat'), 'bestInfo');
        fprintf('  [RANDOM] mean PSNR = %.4f\n', meanP);
    end

    %% ============== B) MASK (STRUCTURED) MODE ==============
    if strcmpi(runMode,'mask') || strcmpi(runMode,'both')
        assert(hasMaskMode && ~isempty(shapeDirs), 'maskRoot 下未找到形状子文件夹：%s', maskRoot);

        outRoot = fullfile(outBase, 'mask', paramTag);
        ensure_dir(outRoot);

        % summary 缓存
        Mode   = {}; Fun = {}; Gam = []; LamRho = []; LamScale = [];
        Sample = {}; Shape = {}; MaskFile = {};
        MissingPct = []; SampRate = []; PSNRv = []; SSIMv = []; TimeV = [];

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
                    mask = S.mask;

                    % 更鲁棒：任何非零都视为观测
                    mask  = logical(mask ~= 0);

                    if ~isequal(size(mask), [H, W])
                        warning('[skip] %s mask尺寸不一致', matPath);
                        continue;
                    end

                    Omega   = mask;     % 1=观测
                    missing = ~Omega;   % 1=缺失（评估区）
                    den = nnz(missing);
                    if den == 0
                        warning('[skip] %s 缺失区为空（mask可能全1或约定反了）', matPath);
                        continue;
                    end

                    missPct  = 100 * den / numel(missing);
                    sampRate = nnz(Omega) / numel(Omega);

                    maskStem = regexprep(matName, '\.mat$','');
                    saveName = sprintf('%s_IRNN_%s_%s.mat', sampleStem, shapeName, maskStem);
                    savePath = fullfile(shapeOut, saveName);

                    if exist(savePath,'file')
                        continue;
                    end

                    omega = find(Omega==1);
                    M = opRestriction(H*W, omega);

                    x = Xfull01(:);
                    y = M(x, 1);

                    lambda_Init = max(abs(M(y,2))) * lambdaScale;

                    tic;
                    Xrec01 = IRNN(fun, y, M, H, W, gamma, lambda_Init, lambda_rho, tol);
                    timeSec = toc;

                    Xrec01 = max(min(Xrec01,1),0);
                    Xrecover = Xrec01 * s + xm;
                    Xrecover = max(min(Xrecover,255),0);

                    Psnr       = PSNR(Xfull0, Xrecover, missing);
                    Ssim_local = SSIM_masked_gray(Xfull0, Xrecover, missing);

                    if saveRecon
                        save(savePath, 'Xrecover','Xrec01', 'Psnr','Ssim_local', ...
                            'fun','gamma','lambda_Init','lambda_rho','lambdaScale','tol', ...
                            'imgName','matName','shapeName','missPct','sampRate','xm','s','timeSec');
                    else
                        save(savePath, 'Psnr','Ssim_local', ...
                            'fun','gamma','lambda_Init','lambda_rho','lambdaScale','tol', ...
                            'imgName','matName','shapeName','missPct','sampRate','xm','s','timeSec');
                    end

                    Mode{end+1,1}      = 'mask';
                    Fun{end+1,1}       = fun;
                    Gam(end+1,1)       = gamma;
                    LamRho(end+1,1)    = lambda_rho;
                    LamScale(end+1,1)  = lambdaScale;
                    Sample{end+1,1}    = sampleStem;
                    Shape{end+1,1}     = shapeName;
                    MaskFile{end+1,1}  = matName;
                    MissingPct(end+1,1)= missPct;
                    SampRate(end+1,1)  = sampRate;
                    PSNRv(end+1,1)     = Psnr;
                    SSIMv(end+1,1)     = Ssim_local;
                    TimeV(end+1,1)     = timeSec;
                end
            end
        end

        T_mask = table(Mode,Fun,Gam,LamRho,LamScale,Sample,Shape,MaskFile,MissingPct,SampRate,PSNRv,SSIMv,TimeV, ...
            'VariableNames', {'mode','fun','gamma','lambda_rho','lambdaScale','sample','shape','maskFile','missingPct','sampRate','psnr','ssim','timeSec'});

        save(fullfile(outRoot, 'summary_mask.mat'), 'T_mask', ...
            'fun','gamma','lambda_rho','lambdaScale','tol');

        writetable(T_mask, fullfile(outRoot, 'summary_mask.csv'));

        meanP = mean(T_mask.psnr(~isnan(T_mask.psnr)));
        bestInfo = struct('paramTag',paramTag,'fun',fun,'gamma',gamma,'lambda_rho',lambda_rho,'lambdaScale',lambdaScale,'mean_psnr',meanP);
        save(fullfile(outRoot, 'best_mask.mat'), 'bestInfo');
        fprintf('  [MASK] mean PSNR = %.4f\n', meanP);
    end

end
end
end
end

fprintf('\n✅ HPO 完成：%s\n', outBase);

%% ============================ local functions ============================
function ensure_dir(p)
    if ~exist(p,'dir'), mkdir(p); end
end

function tag = val_to_tag(v)
    if isnan(v), tag = 'NaN'; return; end
    s = num2str(v, '%.6g');
    s = strrep(s, '.', 'p');
    s = strrep(s, '-', 'm');
    s = strrep(s, 'e+', 'e');
    s = regexprep(s, 'e\-([0-9]+)', 'em$1');
    tag = s;
end
