%% ===============================================================
% 批处理：多图片 × 多 mask（连续损失）→ 直接调用 SVT_MC 恢复 + 结果落盘
%
% 目录结构：
%   图像根(imgRoot)
%       ├─ 16个 *.tif
%   掩码根(maskRoot)
%       ├─ 形状A（文件夹）
%       │    ├─ *.mat（每个内含 logical mask，1=观测，0=缺失）
%       ├─ 形状B（文件夹）
%       ├─ 形状C（文件夹）
%       └─ 形状D（文件夹）
%   输出根(outRoot)
%       ├─ <样本名>（一级）
%       │    ├─ <形状A>（二级）
%       │    │    ├─ <样本名>_SVT_<形状A>_<掩码文件名去后缀>.mat
%       │    └─ <形状B> ...
%
% 依赖：
%   - Core_files 目录下：PSNR.m、SSIM_masked_gray.m 等
%   - 求解器：SVT_MC.m（保持不变）
%   - 掩码 .mat 中必须有 logical 变量 `mask`（大小与图像一致）
% ===============================================================

clear; clc; close all;
addpath('../Core_files');   % <- 确保包含 PSNR.m / SSIM_masked_gray.m 等
% 如果 SVT_MC.m 不在当前路径，请自行 addpath 到 SVT_MC.m 所在目录

%% ------------------ 路径设置（请核对） ------------------
imgRoot  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\核范数矩阵本身稀疏正则约束模型\image_data'; % 16张tif
maskRoot = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\核范数矩阵本身稀疏正则约束模型\MASK';      % 4个形状子文件夹
outRoot  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\核范数矩阵本身稀疏正则约束模型\连续损失6%损失效果\M4'; % 输出根

if ~exist(outRoot,'dir'), mkdir(outRoot); end

%% ------------------ 扫描图像与掩码形状 ------------------
imgInfo = dir(fullfile(imgRoot, '*.tif'));
assert(~isempty(imgInfo), '图像目录下未找到任何 .tif：%s', imgRoot);

shapeDirsAll = dir(maskRoot);
isShapeDir   = [shapeDirsAll.isdir] & ~ismember({shapeDirsAll.name},{'.','..'});
shapeDirs    = shapeDirsAll(isShapeDir);
assert(~isempty(shapeDirs), '掩码根目录下未找到任何形状子文件夹：%s', maskRoot);

%% ------------------ 固定超参数（去除缺失率自适应） ------------------
mu      = 0.1;     % 固定权重：传入 SVT_MC 的 mu（SVT_MC 内部：lambda = mu * sigma1(M)）
maxIter = 300;
eps     = 1e-4;

%% ------------------ 主循环：样本 × 形状 × 掩码 ------------------
for pi = 1:numel(imgInfo)
    imgName = imgInfo(pi).name;                          % e.g. '01Plain_6.tif'
    imgPath = fullfile(imgRoot, imgName);

    % --- 读入图像（若是 RGB 则转灰度） ---
    I = imread(imgPath);
    if ndims(I) == 3
        I = rgb2gray(I);
    end
    Xfull = double(I);
    [H, W] = size(Xfull);

    % 为该样本创建一级输出目录
    sampleStem = imgName(1:end-4);                       % 去掉 .tif
    sampleOut  = fullfile(outRoot, sampleStem);
    if ~exist(sampleOut,'dir'), mkdir(sampleOut); end

    fprintf('\n==== Sample [%d/%d]: %s ====\n', pi, numel(imgInfo), imgName);

    % 遍历每种形状的 mask 文件夹
    for si = 1:numel(shapeDirs)
        shapeName = shapeDirs(si).name;                  % e.g. '圆形mask'
        shapePath = fullfile(maskRoot, shapeName);

        % 为该形状创建二级输出目录
        shapeOut = fullfile(sampleOut, shapeName);
        if ~exist(shapeOut,'dir'), mkdir(shapeOut); end

        % 读取该形状下的掩码 .mat 列表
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

            % --- 输出文件路径 ---
            maskStem = regexprep(matName, '\.mat$','');
            saveName = sprintf('%s_SVT_%s_%s.mat', sampleStem, shapeName, maskStem);
            savePath = fullfile(shapeOut, saveName);

            if exist(savePath, 'file')
                continue;
            end

            % =========================================================
            % 合并自 SVT_MC_gray 的功能：构造观测矩阵并调用 SVT_MC
            % =========================================================
            Omega = mask;              % 1=观测，0=缺失
            M     = Xfull .* Omega;    % 观测矩阵，缺失处置 0

            % --- 调用 SVT_MC 做补全（mu 固定） ---
            [Xrecover, it] = SVT_MC(M, Omega, mu, maxIter, eps);

            % --- 裁剪至 [0,255] ---
            Xrecover = max(min(Xrecover, 255), 0);

            % --- 仅缺失区评估（直接用 ~Omega，不再引入 missing/miss_ratio/miss_pct 变量） ---
            Psnr       = PSNR(Xfull, Xrecover, ~Omega);
            Ssim_local = SSIM_masked_gray(Xfull, Xrecover, ~Omega);

            % --- 保存信息（移除所有 miss* 相关保存字段） ---
            mask_shape = shapeName;   %#ok<NASGU>
            mask_file  = matName;     %#ok<NASGU>

            save(savePath, ...
                'Xrecover','Psnr','Ssim_local', ...
                'mu','maxIter','eps','it', ...
                'mask_shape','mask_file', ...
                'imgName','matName');

            fprintf('    - [%d/%d] %s | mu=%.4f | PSNR=%.2f | SSIM=%.4f\n', ...
                ki, numel(mats), maskStem, mu, Psnr, Ssim_local);

            % 如需调试查看，可放开可视化（建议批处理时关闭）
            %{
            figure(1); clf;
            subplot(1,3,1); imshow(uint8(Xfull));    title('GT');
            subplot(1,3,2); imshow(Omega);           title('mask (1=obs,0=miss)');
            subplot(1,3,3); imshow(uint8(Xrecover)); title(sprintf('Recon  PSNR=%.2f  SSIM=%.4f', Psnr, Ssim_local));
            drawnow;
            %}
        end
    end
end

fprintf('\n✅ 全部处理完成。结果已保存到：\n%s\n', outRoot);
