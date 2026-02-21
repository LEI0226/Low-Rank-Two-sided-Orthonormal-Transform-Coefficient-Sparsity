%% ===============================================================
% 批处理：多图片 × 多 mask（连续损失）→ LRTV Hard-Projection 恢复 + 结果落盘
%
% 目录结构（与 SVT 脚本保持一致）：
%   图像根(imgRoot)
%       ├─ 16个 *.tif
%   掩码根(maskRoot)
%       ├─ 形状A（文件夹）
%       │    ├─ *.mat（每个内含 logical mask，1=观测，0=缺失）
%       ├─ 形状B（文件夹）
%       ├─ 形状C（文件夹）
%       └─ ...
%   输出根(outRoot)
%       ├─ <样本名>（一级）
%       │    ├─ <形状A>（二级）
%       │    │    ├─ <样本名>_LRTV_<形状A>_<掩码文件名去后缀>.mat
%       │    └─ <形状B> ...
%
% 依赖：
%   - Core_files 目录下：PSNR.m、SSIM_masked_gray.m 等
%   - 求解器：lrtv_mc_admm.m（HARD-PROJECTION 版本）
%   - 掩码 .mat 中必须有 logical 变量 `mask`（大小与图像一致）
% ===============================================================

clear; clc; close all;
addpath('../Core_files');   % <- 确保包含 PSNR.m / SSIM_masked_gray.m 等
% 如果 lrtv_mc_admm.m 不在当前路径，请自行 addpath 到其所在目录

%% ------------------ 路径设置（请核对） ------------------
imgRoot  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\低秩加TV先验模型 - 改进版本\image_data';
maskRoot = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\低秩加TV先验模型 - 改进版本\MASK';
outRoot  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\低秩加TV先验模型 - 改进版本\M2';

if ~exist(outRoot,'dir'), mkdir(outRoot); end

%% ------------------ 固定超参数（不做缺失率自适应） ------------------
% HARD-PROJECTION 内核内部使用：
%   tau_nuc = lambda_nuc * sigma1(Mobs)
%   tau_tv  = lambda_tv  * sigma1(Mobs)
lambda_nuc = 0.01;
lambda_tv  = 0.00001;

%% ------------------ 求解器参数（与阈值无关） ------------------
opts               = struct();
opts.mu1           = 1e-3;
opts.mu2           = 1e-3;
opts.maxit         = 300;
opts.tol           = 1e-5;
opts.cg_maxit      = 200;
opts.cg_tol        = 5e-5;
opts.verbose       = 1;
opts.tv_model      = 'iso';      % 'aniso' 或 'iso'

% 你现在不再需要自适应 mu 的话，这些字段即使写在 opts 里也不会被“精简内核”用到；
% 若你的内核仍保留 over-relax / dual-damp，则保留下面两项即可。
opts.over_relax    = 1.6;        % 若内核已移除过松弛，此字段无效
opts.dual_damp     = 0.9;        % 若内核已移除对偶阻尼，此字段无效

%% ------------------ 扫描图像与掩码形状（与 SVT 一致） ------------------
imgInfo = dir(fullfile(imgRoot, '*.tif'));
assert(~isempty(imgInfo), '图像目录下未找到任何 .tif：%s', imgRoot);

shapeDirsAll = dir(maskRoot);
isShapeDir   = [shapeDirsAll.isdir] & ~ismember({shapeDirsAll.name},{'.','..'});
shapeDirs    = shapeDirsAll(isShapeDir);
assert(~isempty(shapeDirs), '掩码根目录下未找到任何形状子文件夹：%s', maskRoot);

%% ------------------ 主循环：样本 × 形状 × 掩码（与 SVT 一致） ------------------
for pi = 1:numel(imgInfo)
    imgName = imgInfo(pi).name;                  % e.g. '01Plain_6.tif'
    imgPath = fullfile(imgRoot, imgName);

    % --- 读入图像（若是 RGB 则转灰度） ---
    I = imread(imgPath);
    if ndims(I) == 3
        I = rgb2gray(I);
    end
    Xfull = double(I);
    [H, W] = size(Xfull);

    % 为该样本创建一级输出目录：outRoot/<样本名>
    sampleStem = imgName(1:end-4);               % 去掉 .tif
    sampleOut  = fullfile(outRoot, sampleStem);
    if ~exist(sampleOut,'dir'), mkdir(sampleOut); end

    fprintf('\n==== Sample [%d/%d]: %s ====\n', pi, numel(imgInfo), imgName);

    % 遍历每种形状的 mask 文件夹
    for si = 1:numel(shapeDirs)
        shapeName = shapeDirs(si).name;          % e.g. '混合mask输出_随机分布_严格6pct'
        shapePath = fullfile(maskRoot, shapeName);

        % 二级输出目录：outRoot/<样本名>/<形状名>
        shapeOut = fullfile(sampleOut, shapeName);
        if ~exist(shapeOut,'dir'), mkdir(shapeOut); end

        mats = dir(fullfile(shapePath, '*.mat'));
        if isempty(mats)
            warning('形状文件夹无 .mat：%s（跳过）', shapePath);
            continue;
        end

        fprintf('  ▸ Shape: %s | masks = %d\n', shapeName, numel(mats));

        % 遍历每个掩码文件
        for ki = 1:numel(mats)
            matName = mats(ki).name;
            matPath = fullfile(mats(ki).folder, matName);

            % --- 读取 mask（要求 logical, 1=观测, 0=缺失） ---
            S = load(matPath);
            if ~isfield(S,'mask')
                warning('    [skip] %s 缺少变量 mask', matPath);
                continue;
            end
            mask = S.mask;
            if ~islogical(mask)
                warning('    [skip] %s 的 mask 不是 logical', matPath);
                continue;
            end
            if ~isequal(size(mask), [H, W])
                warning('    [skip] %s 的 mask 尺寸与图像不一致', matPath);
                continue;
            end

            % --- 输出文件路径（与 SVT 命名风格一致，只是把 SVT 换成 LRTV） ---
            maskStem = regexprep(matName, '\.mat$','');
            saveName = sprintf('%s_LRTV_%s_%s.mat', sampleStem, shapeName, maskStem);
            savePath = fullfile(shapeOut, saveName);

            if exist(savePath, 'file')
                continue;
            end

            % =========================================================
            % 构造观测并调用 LRTV Hard-Projection
            % =========================================================
            Omega = mask;              % 1=观测，0=缺失
            Mobs  = Xfull .* Omega;    % 观测矩阵，缺失处置 0

            % --- 调用 LRTV（HARD-PROJECTION 内核） ---
            [Xrecover, out] = lrtv_mc_admm(Mobs, Omega, lambda_nuc, lambda_tv, opts);

            % --- 裁剪至 [0,255] ---
            Xrecover = max(min(Xrecover, 255), 0);

            % --- 仅缺失区评估（与 SVT 一致：直接用 ~Omega） ---
            Psnr       = PSNR(Xfull, Xrecover, ~Omega);
            Ssim_local = SSIM_masked_gray(Xfull, Xrecover, ~Omega);

            % --- 保存信息（字段风格对齐 SVT：mask_shape/mask_file/imgName/matName） ---
            mask_shape = shapeName;   %#ok<NASGU>
            mask_file  = matName;     %#ok<NASGU>

            % 额外保存：LRTV 的超参 & 输出（不影响“风格一致”，只是不丢信息）
            % 如果你想“完全像 SVT 一样极简保存”，可以把下面这些删掉。
            it = numel(out.hist.obj); %#ok<NASGU>  % 迭代次数（从 hist 长度拿）

            save(savePath, ...
                'Xrecover','Psnr','Ssim_local', ...
                'lambda_nuc','lambda_tv','opts','out','it', ...
                'mask_shape','mask_file', ...
                'imgName','matName');

            fprintf('    - [%d/%d] %s | lN=%.4g lT=%.4g | PSNR=%.2f | SSIM=%.4f\n', ...
                ki, numel(mats), maskStem, lambda_nuc, lambda_tv, Psnr, Ssim_local);
        end
    end
end

fprintf('\n✅ 全部处理完成。结果已保存到：\n%s\n', outRoot);
