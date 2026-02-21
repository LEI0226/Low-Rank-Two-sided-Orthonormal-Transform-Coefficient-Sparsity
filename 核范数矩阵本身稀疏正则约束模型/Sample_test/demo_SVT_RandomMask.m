%% demo_SVT_MC_batch_gray_merged.m
clear; clc; close all;

addpath('../Core_files');   % 需要：PSNR.m  SSIM_masked_gray.m 等

% ---------- 路径设置 ----------
imgDir = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\核范数矩阵本身稀疏正则约束模型\image_data';
outDir = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\核范数矩阵本身稀疏正则约束模型\output3';
if ~exist(outDir,'dir'); mkdir(outDir); end

% ---------- 读取 image_data 中所有 .tif ----------
imgInfo = dir(fullfile(imgDir, '*.tif'));
assert(~isempty(imgInfo), '⚠️ image_data 文件夹内未找到任何 .tif 图像');

% ---------- 固定超参数 ----------
mu      = 0.1;       % 固定：传入 SVT_MC 的缩放系数（SVT_MC 内部用 lambda = mu * sigma1）
maxIter = 300;
eps     = 1e-4;

% ---------- 生成随机掩码的随机种子 ----------
rng(2017);

for picIndex = 1:numel(imgInfo)
    fprintf('picIndex = %d / %d\n', picIndex, numel(imgInfo));

    pic_name = imgInfo(picIndex).name;

    % ---------- 读图并转 double（若是 RGB 则转灰度） ----------
    Xraw = imread(fullfile(imgDir, pic_name));
    if ndims(Xraw) == 3
        Xraw = rgb2gray(Xraw);
    end
    Xfull = double(Xraw);

    [sizem, sizen] = size(Xfull);

    % ---------- 预生成随机矩阵（与原脚本一致） ----------
    ind0 = randi(10, sizem, sizen) - 1;   % 取值 {0,1,...,9}

    % ---------- 为每个样本建子文件夹 ----------
    sampleFolder = pic_name(1:end-4);
    sampleDir    = fullfile(outDir, sampleFolder);
    if ~exist(sampleDir,'dir'); mkdir(sampleDir); end

    for noiseLevel = 1:9
        fprintf('  noiseLevel = %d\n', noiseLevel);

        % =========================================================
        % 修改：noiseLevel=1 -> 缺失10%，noiseLevel=9 -> 缺失90%
        % 说明：ind0 均匀取 {0,...,9}
        %      Omega = (ind0 < thr) 的观测率 = thr/10
        %      令 thr = 10 - noiseLevel，则缺失率 = noiseLevel/10
        % =========================================================
        thr   = 10 - noiseLevel;        % thr=9..1
        Omega = (ind0 < thr);           % 1=观测，0=缺失
        Omega = logical(Omega);

        % 观测矩阵：缺失处置 0
        M = Xfull .* Omega;

        % 缺失掩码：1=缺失，0=观测（用于 masked PSNR/SSIM）
        missing = ~Omega;

        % 保存名保持原风格（noiseLevel 现在直观表示缺失比例：10%~90%）
        dataName = sprintf('%s_Nuclear-SR-randomMask_noiseLevel_%d.mat', sampleFolder, noiseLevel);
        savePath = fullfile(sampleDir, dataName);

        if exist(savePath, 'file')
            continue;
        end

        % ========== 调用 SVT 核心 ==========
        [Xrecover, it] = SVT_MC(M, Omega, mu, maxIter, eps);

        % ========== 裁剪 ==========
        Xrecover = max(min(Xrecover, 255), 0);

        % ========== 评价：仅缺失区 ==========
        Psnr       = PSNR(Xfull, Xrecover, missing);
        Ssim_local = SSIM_masked_gray(Xfull, Xrecover, missing);

        % 为兼容你原先保存字段，这里保留 lambda 变量名（其含义等同于 mu）
        lambda = mu;

        save(savePath, 'Xrecover','Psnr','Ssim_local', ...
                       'lambda','mu','maxIter','eps','it', ...
                       'noiseLevel','pic_name');
    end
end
