%% ===============================================================
% demo_Sp_lp_new_randomMask_batch.m
% 《批量随机缺失 + Sp-lp-new（Schatten-p1 + l_p2）矩阵补全实验脚本》
%
% 目的：
%   对 imgDir 中全部灰度 *.tif 图像，做 9 档随机缺失（缺失率 10%~90%），
%   用 Sp_lp_new 恢复，并在【缺失区域】计算 PSNR/SSIM，按样本建子文件夹保存 .mat
%
% 随机缺失映射（✅符合你的要求）：
%   noiseLevel = 1 -> 缺失 10%
%   noiseLevel = 9 -> 缺失 90%
%   实现：ind0 ∈ {0..9}，thr=10-noiseLevel，Omega=(ind0<thr) 为观测(1)
%
% 归一化（按作者 demo）：
%   xm=min(Xgt), Io=Xgt-xm, s=max(Io), Xnorm=Io/s
%   在 Xnorm 上补全 -> Xrec_norm
%   反归一化：Xrec = Xrec_norm*s + xm（再裁剪到[0,255]）
%
% 固定超参数（按你给的 demo）：
%   gamma=1, p1=0.1, p2=0.2, maxIter=1000, tol=1e-4
%
% 依赖（放到 Core_files 或当前路径）：
%   - Sp_lp_new.m
%   - PSNR.m              （missing=1 区域 PSNR）
%   - SSIM_masked_gray.m  （missing=1 区域 SSIM）
% ===============================================================

clear; clc; close all;

%% ---------------- 路径设置（按需修改） ----------------
addpath('Core_files'); % 若 PSNR/SSIM 在此

imgDir = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\Schatten-p\Sp_lp_new\image_data';
outDir = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\Schatten-p\Sp_lp_new\outputrandom';
if ~exist(outDir,'dir'), mkdir(outDir); end

%% ---------------- 超参数（按 demo） ----------------
tol     = 1e-4;
maxIter = 1000;
gamma   = 1;
p1      = 0.1;
p2      = 0.2;

%% ---------------- 读取所有 tif ----------------
imgInfo = dir(fullfile(imgDir,'*.tif'));
assert(~isempty(imgInfo), '⚠️ imgDir 内未找到任何 .tif 图像');
pic_list = {imgInfo.name};
picNum   = numel(pic_list);

for picIndex = 1:picNum
    fprintf('\n[%d/%d] %s\n', picIndex, picNum, pic_list{picIndex});
    pic_name = pic_list{picIndex};

    % ---------- 读图 & 灰度 ----------
    Xraw = imread(fullfile(imgDir, pic_name));
    if ndims(Xraw)==3, Xraw = rgb2gray(Xraw); end
    Xgt = double(Xraw);                 % 原灰度域（0..255）
    [H,W] = size(Xgt);

    % ---------- 0-1 归一化（按 demo） ----------
    xm = min(Xgt(:));
    Io = Xgt - xm;
    s  = max(Io(:));
    if s > 0
        Xnorm = Io / s;
    else
        Xnorm = zeros(size(Xgt));
    end

    % ---------- 固定随机掩码基底（每张图都一致） ----------
    rng(2017);
    ind0 = randi(10, H, W) - 1;     % 0..9

    for noiseLevel = 1:9
        missingPct  = 10*noiseLevel;            % 10..90
        thr         = 10 - noiseLevel;          % 9..1
        Omega       = logical(ind0 < thr);      % 1=观测, 0=缺失
        missingMask = ~Omega;                   % 1=缺失(评估区)

        % 采样图（在归一化域）
        mask_image = Xnorm .* Omega;

        % ---------- 保存路径：每个样本建子文件夹 ----------
        sampleFolder = pic_name(1:end-4);
        sampleDir = fullfile(outDir, sampleFolder);
        if ~exist(sampleDir,'dir'), mkdir(sampleDir); end
        saveName = sprintf('%s_Sp-lp-new_randomMask_noiseLevel_%d.mat', sampleFolder, noiseLevel);
        savePath = fullfile(sampleDir, saveName);

        if exist(savePath,'file')
            fprintf('  - noiseLevel=%d (miss=%d%%) 已存在，跳过\n', noiseLevel, missingPct);
            continue;
        end

        % ---------- Sp-lp-new 补全 ----------
        try
            tic;
            Xrec_norm = Sp_lp_new_baseline(mask_image, Omega, gamma, p2, maxIter, tol);
            timeSec = toc;

            % 约束到 [0,1]
            Xrec_norm = max(min(Xrec_norm,1),0);

            % 反归一化回原灰度域
            Xrecover = Xrec_norm * s + xm;
            Xrecover = max(min(Xrecover,255),0);

            % 指标：仅缺失区
            Psnr_missing = PSNR(Xgt, Xrecover, missingMask);
            Ssim_missing = SSIM_masked_gray(Xgt, Xrecover, missingMask);

            save(savePath, ...
                'Xrecover','Psnr_missing','Ssim_missing', ...
                'gamma','p1','p2','maxIter','tol', ...
                'noiseLevel','missingPct','pic_name','timeSec','xm','s');

            fprintf('  - noiseLevel=%d (miss=%d%%) | PSNR=%.2f | SSIM=%.4f | t=%.3fs\n', ...
                noiseLevel, missingPct, Psnr_missing, Ssim_missing, timeSec);

        catch ME
            warning('  [FAIL] %s | noiseLevel=%d | %s', pic_name, noiseLevel, ME.message);
            Psnr_missing = NaN; Ssim_missing = NaN; timeSec = NaN;
            save(savePath, ...
                'Psnr_missing','Ssim_missing', ...
                'gamma','p1','p2','maxIter','tol', ...
                'noiseLevel','missingPct','pic_name','timeSec','xm','s','ME');
        end
    end
end

fprintf('\n✅ 全部 randomMask 实验完成：%s\n', outDir);
