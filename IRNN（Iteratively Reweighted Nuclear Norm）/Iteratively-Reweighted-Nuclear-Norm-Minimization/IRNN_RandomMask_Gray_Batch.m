%% ===============================================================
% IRNN_RandomMask_Gray_Batch.m
%
% 批量实验驱动脚本（IRNN Matrix Completion, Gray）
% - 对 imgDir 下全部 *.tif 灰度图做 9 档随机像素缺失(10%~90%)
% - 关键映射：noiseLevel=1 -> 缺失10%，noiseLevel=9 -> 缺失90%
% - 调用 IRNN 进行非凸非光滑低秩矩阵补全（基于奇异值非凸惩罚）
% - 保存 .mat 结果，并可选显示恢复效果与 PSNR/SSIM
%
% 输出：每图×9档 → <原图>_IRNN_noiseLevel_k_fun_lp_gamma_0.35.mat
% 字段 {Xrecover01,Xrecover,Psnr,Ssim_local,fun,gamma,lambda_Init,lambda_rho,
%       noiseLevel,missingPct,pic_name,mask,missing,samp_rate,maxIter,tol,xmin,xrange,timeSec}
%
% 依赖（请确保这些函数在路径内）：
%   IRNN.m
%   opRestriction.m
%   PSNR.m                 % third arg: missing(1=缺失)
%   SSIM_masked_gray.m     % missing(1=缺失)
%   nonconvex_funs/*.m     % lp_sg / scad_sg / ...
%% ===============================================================

clear; clc; close all;

% 把本脚本所在目录加入路径（确保能找到 IRNN / nonconvex_funs / Core_files）
thisFile = mfilename('fullpath');
[thisDir,~,~] = fileparts(thisFile);
addpath(genpath(thisDir));

% ---------- 自定义输入/输出路径 ----------
imgDir = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\IRNN（Iteratively Reweighted Nuclear Norm）\Iteratively-Reweighted-Nuclear-Norm-Minimization\image_data';
outDir = fullfile(thisDir, 'out_random');
if ~exist(outDir,'dir'), mkdir(outDir); end

% ---------- 读取图像 ----------
imgInfo  = dir(fullfile(imgDir, '*.tif'));
assert(~isempty(imgInfo), '⚠️ 输入文件夹内未找到任何 .tif 图像：%s', imgDir);

pic_list = {imgInfo.name};
picNum   = numel(pic_list);

% ---------- IRNN 超参数设置 ----------
fun   = 'lp';      % 'lp' / 'scad' / 'logarithm' / 'mcp' / 'etp'
gamma = 0.35;      % lp: 0<p<1
lambda_rho  = 0.5; % lambda 更新比例（原 demo）
lambdaScale = 1000;

% ---------- 迭代/停止设置（仅记录） ----------
maxIter = NaN;
tol     = NaN;

% ---------- 可选显示 ----------
showFigures = false;

% ---------- 固定随机种子（整次实验可复现，但不同图像 mask 不同） ----------
rng(2017);

for picIndex = 1:picNum
    fprintf('\n=== Processing %d/%d ===\n', picIndex, picNum);
    pic_name = pic_list{picIndex};

    % ---------- 读取原图（灰度） ----------
    Xfull0 = double(imread(fullfile(imgDir, pic_name)));
    if ndims(Xfull0) == 3
        Xfull0 = Xfull0(:,:,1);
    end
    [m, n] = size(Xfull0);

    % ---------- 归一化到 [0,1] ----------
    xmin   = min(Xfull0(:));
    Xshift = Xfull0 - xmin;
    xrange = max(Xshift(:));
    Xfull01 = Xshift / (xrange + eps);   % in [0,1]

    % ---------- 为该图生成随机基底（0..9），9档共用 ----------
    ind0 = randi(10, m, n) - 1;          % 0..9

    for noiseLevel = 1:9
        % =========================================================
        % 目标：noiseLevel=1 -> 缺失10%，noiseLevel=9 -> 缺失90%
        % ind0 均匀取 {0,...,9}
        % 令 thr = 10 - noiseLevel，则观测率 = thr/10，缺失率 = noiseLevel/10
        % mask=1 观测, mask=0 缺失
        % =========================================================
        missingPct = noiseLevel * 10;

        thr  = 10 - noiseLevel;          % thr=9..1
        mask = double(ind0 < thr);       % 1=观测, 0=缺失
        missing = 1 - mask;              % 1=缺失(评估区), 0=观测
        samp_rate = mean(mask(:));       % 实际观测比例

        fprintf('  noiseLevel=%d | miss=%d%% | samp=%.3f\n', noiseLevel, missingPct, samp_rate);

        % ---------- 保存路径 ----------
        sampleFolder = sprintf('%s_IRNN_fun_%s_gamma_%s', pic_name(1:end-4), fun, num2str(gamma));
        sampleDir = fullfile(outDir, sampleFolder);
        if ~exist(sampleDir,'dir'), mkdir(sampleDir); end

        dataName = sprintf('%s_IRNN_noiseLevel_%d_fun_%s_gamma_%s.mat', ...
            pic_name(1:end-4), noiseLevel, fun, num2str(gamma));
        savePath = fullfile(sampleDir, dataName);

        if exist(savePath,'file')
            fprintf('    - 已存在，跳过：%s\n', dataName);
            continue;
        end

        % ---------- 构造线性算子 M = opRestriction(m*n, omega) ----------
        omega = find(mask == 1);         % 观测索引（线性）
        M = opRestriction(m*n, omega);

        % ---------- 观测向量 y ----------
        x = Xfull01(:);
        y = M(x, 1);

        % ---------- lambda 初始化（原 demo：*1000） ----------
        lambda_Init = max(abs(M(y, 2))) * lambdaScale;

        % ---------- IRNN ----------
        tic;
        try
            Xrecover01 = IRNN(fun, y, M, m, n, gamma, lambda_Init, lambda_rho);
            timeSec = toc;

            Xrecover01 = min(max(Xrecover01, 0), 1);
            Xrecover   = Xrecover01 * (xrange + eps) + xmin;     % 回到 0..255
            Xrecover   = max(min(Xrecover, 255), 0);

            % ---------- 指标：仅缺失区 ----------
            Psnr       = PSNR(Xfull0, Xrecover, missing);
            Ssim_local = SSIM_masked_gray(Xfull0, Xrecover, missing);

            fprintf('    - PSNR=%.2f | SSIM=%.4f | t=%.3fs\n', Psnr, Ssim_local, timeSec);

            save(savePath, 'Xrecover01','Xrecover','Psnr','Ssim_local', ...
                           'fun','gamma','lambda_Init','lambda_rho','lambdaScale', ...
                           'noiseLevel','missingPct','pic_name','mask','missing','samp_rate', ...
                           'maxIter','tol','xmin','xrange','timeSec');

            if showFigures
                Xmiss01 = Xfull01 .* mask;
                figure; imshow(Xfull01,[]);   title('Original (norm)');
                figure; imshow(Xmiss01,[]);   title(sprintf('Masked (miss=%d%%)', missingPct));
                figure; imshow(Xrecover01,[]);title(sprintf('IRNN rec | PSNR=%.2f', Psnr));
            end

        catch ME
            timeSec = toc;
            warning('    [FAIL] %s | miss=%d%% | %s', pic_name(1:end-4), missingPct, ME.message);
            Psnr = NaN; Ssim_local = NaN;

            save(savePath, 'Psnr','Ssim_local', ...
                           'fun','gamma','lambda_Init','lambda_rho','lambdaScale', ...
                           'noiseLevel','missingPct','pic_name','mask','missing','samp_rate', ...
                           'maxIter','tol','xmin','xrange','timeSec','ME');
        end
    end
end

fprintf('\n✅ IRNN random 缺失实验完成：\n%s\n', outDir);
