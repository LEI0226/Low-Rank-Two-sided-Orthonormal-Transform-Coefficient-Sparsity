%% ===============================================================
% demo_Sp_lp_new_mask_batch.m
% 《批量固定MASK + Sp-lp-new（Schatten-p1 + l_p2）矩阵补全实验脚本》
%
% 目的：
%   对 imgDir 中全部灰度 *.tif 图像，读取 maskRoot 下各形状子文件夹内 *.mat 掩码，
%   用 Sp_lp_new 恢复，并在【缺失区域】计算 PSNR/SSIM，结构化保存 .mat
%
% mask 约定：
%   Omega = 1 表示观测，0 表示缺失
%   missingMask = ~Omega 用于指标计算
%
% 归一化（按作者 demo）：
%   xm=min(Xgt), Io=Xgt-xm, s=max(Io), Xnorm=Io/s
%   在 Xnorm 上补全 -> Xrec_norm
%   反归一化：Xrec = Xrec_norm*s + xm（再裁剪到[0,255]）
%
% 依赖：
%   - Sp_lp_new.m
%   - Core_files/PSNR.m
%   - Core_files/SSIM_masked_gray.m
% ===============================================================

clear; clc; close all;

%% ---------------- 路径设置（按需修改） ----------------
addpath('Core_files'); % PSNR/SSIM 在此
% addpath('...Sp_lp_new.m所在目录...'); % 若不在路径，请自行 addpath

imgDir   = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\Schatten-p\Sp_lp_new\image_data';
maskRoot = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\Schatten-p\Sp_lp_new\MASK';

outBase  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\Schatten-p\Sp_lp_new\output_mask_Sp_lp_new';
if ~exist(outBase,'dir'), mkdir(outBase); end

%% ---------------- 超参数（按需修改） ----------------
tol     = 1e-4;
maxIter = 1000;
gamma   = 1;
p1      = 0.9;
p2      = 0.2;

% 按参数建子目录，避免覆盖
paramTag = sprintf('g_%s_p1_%s_p2_%s_it_%d', val_to_tag(gamma), val_to_tag(p1), val_to_tag(p2), maxIter);
outDir   = fullfile(outBase, paramTag);
if ~exist(outDir,'dir'), mkdir(outDir); end

fprintf('== Sp-lp-new MASK MODE ==\n  outDir: %s\n  gamma=%g, p1=%g, p2=%g, maxIter=%d, tol=%g\n\n', ...
    outDir, gamma, p1, p2, maxIter, tol);

%% ---------------- 扫描图像 ----------------
imgInfo = dir(fullfile(imgDir,'*.tif'));
assert(~isempty(imgInfo), '⚠️ imgDir 内未找到任何 .tif 图像：%s', imgDir);

%% ---------------- 扫描 mask 形状子目录 ----------------
shapeDirsAll = dir(maskRoot);
isShapeDir   = [shapeDirsAll.isdir] & ~ismember({shapeDirsAll.name},{'.','..'});
shapeDirs    = shapeDirsAll(isShapeDir);
assert(~isempty(shapeDirs), '⚠️ maskRoot 下未找到任何形状子文件夹：%s', maskRoot);

%% ---------------- 主循环 ----------------
for pi = 1:numel(imgInfo)
    imgName = imgInfo(pi).name;
    fprintf('\n[%d/%d] %s\n', pi, numel(imgInfo), imgName);

    % ---------- 读图 & 灰度 ----------
    I = imread(fullfile(imgDir, imgName));
    if ndims(I)==3, I = rgb2gray(I); end
    Xgt = double(I);                 % 原灰度域 0..255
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

    sampleStem = imgName(1:end-4);
    sampleOut  = fullfile(outDir, sampleStem);
    if ~exist(sampleOut,'dir'), mkdir(sampleOut); end

    for si = 1:numel(shapeDirs)
        shapeName = shapeDirs(si).name;
        shapePath = fullfile(maskRoot, shapeName);

        mats = dir(fullfile(shapePath,'*.mat'));
        if isempty(mats)
            warning('形状文件夹无 .mat：%s（跳过）', shapePath);
            continue;
        end

        shapeOut = fullfile(sampleOut, shapeName);
        if ~exist(shapeOut,'dir'), mkdir(shapeOut); end

        for ki = 1:numel(mats)
            matName  = mats(ki).name;
            matPath  = fullfile(mats(ki).folder, matName);
            maskStem = regexprep(matName, '\.mat$','');

            saveName = sprintf('%s_%s_%s.mat', sampleStem, shapeName, maskStem);
            savePath = fullfile(shapeOut, saveName);

            if exist(savePath,'file')
                fprintf('  - %s/%s 已存在，跳过\n', shapeName, maskStem);
                continue;
            end

            % ---------- 读 mask ----------
            S = load(matPath);
            if ~isfield(S,'mask')
                warning('  [skip] %s 缺少变量 mask', matPath);
                continue;
            end

            Omega = S.mask;

            % 统一成 logical -> double(0/1)，兼容 Sp_lp_new 内部 find(mask==1)
            if ~islogical(Omega)
                if isnumeric(Omega)
                    Omega = (Omega ~= 0);
                else
                    warning('  [skip] %s 的 mask 类型不可用', matPath);
                    continue;
                end
            end

            if ~isequal(size(Omega), [H W])
                warning('  [skip] %s 的 mask 尺寸与图像不一致', matPath);
                continue;
            end

            Omega_d = double(Omega);          % ★关键：传给 Sp_lp_new 的 mask
            missingMask = ~Omega;             % 1=缺失(评估区)
            missRate    = nnz(missingMask) / numel(missingMask);

            % 采样图（归一化域）
            mask_image = Xnorm .* Omega_d;

            % ---------- Sp-lp-new 补全 ----------
            try
                tic;
                % ★修复点：第二个参数必须传 Omega_d，而不是不存在的 mask
                Xrec_norm = Sp_lp_new(mask_image, Omega_d, gamma, p1, p2, maxIter, tol);
                timeSec = toc;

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
                    'imgName','shapeName','matName','maskStem', ...
                    'missRate','timeSec','xm','s');

                fprintf('  - %s | %s | miss=%.2f%% | PSNR=%.2f | SSIM=%.4f | t=%.3fs\n', ...
                    shapeName, maskStem, 100*missRate, Psnr_missing, Ssim_missing, timeSec);

            catch ME
                warning('  [FAIL] %s | %s | %s | %s', sampleStem, shapeName, maskStem, ME.message);
                Psnr_missing = NaN; Ssim_missing = NaN; timeSec = NaN;
                save(savePath, ...
                    'Psnr_missing','Ssim_missing', ...
                    'gamma','p1','p2','maxIter','tol', ...
                    'imgName','shapeName','matName','maskStem', ...
                    'missRate','timeSec','xm','s','ME');
            end
        end
    end
end

fprintf('\n✅ 全部 mask 实验完成：%s\n', outDir);

%% ============================ local functions ============================

function tag = val_to_tag(v)
% 0.03 -> "0p03", 1e-4 -> "1em4"
if isnan(v), tag = 'NaN'; return; end
s = num2str(v, '%.6g');
s = strrep(s, '.', 'p');
s = strrep(s, '-', 'm');
s = strrep(s, 'e+', 'e');
s = regexprep(s, 'e\-([0-9]+)', 'em$1');
tag = s;
end
