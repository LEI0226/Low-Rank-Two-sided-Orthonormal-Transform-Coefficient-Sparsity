%% ===============================================================
% 批处理：多图片 × 多 mask（连续损失）→ Nuclear_SR_gray 恢复 + 结果落盘
%
% 输入：
%   imgRoot  : 16 张 *.tif 样本
%   maskRoot : 4 个形状子文件夹，每个文件夹内 ~10 个 .mat（变量名必须为 logical 类型的 mask，1=观测，0=缺失）
%   outRoot  : 输出根目录（按“样本/形状/结果文件.mat”组织）
%
% 模型：
%   Nuclear_SR_gray(Xfull, mask, lambda, beta)
% 指标：
%   Psnr（缺失区）+ Ssim_local（缺失区，使用 SSIM_masked_gray）
%
% 依赖：
%   ../Core_files 目录下的：Nuclear_SR_gray.m、PSNR.m、SSIM_masked_gray.m 等
% ===============================================================

clear; clc; close all;
addpath('../Core_files');   % 如位置不同请改成你的绝对路径

%% ------------------ 路径设置（请根据实际情况核对） ------------------
imgRoot  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\核范数显示基稀疏正则约束模型\image_data';       % 16张tif
maskRoot = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\核范数显示基稀疏正则约束模型\MASK';                                 % 4个形状子文件夹
outRoot  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\核范数显示基稀疏正则约束模型\output';           % 输出根

if ~exist(outRoot,'dir'), mkdir(outRoot); end

%% ------------------ 扫描图像与掩码形状 ------------------
imgInfo = dir(fullfile(imgRoot, '*.tif'));
assert(~isempty(imgInfo), '图像目录下未找到任何 .tif：%s', imgRoot);

shapeDirsAll = dir(maskRoot);
isShapeDir   = [shapeDirsAll.isdir] & ~ismember({shapeDirsAll.name},{'.','..'});
shapeDirs    = shapeDirsAll(isShapeDir);
assert(~isempty(shapeDirs), '掩码根目录下未找到任何形状子文件夹：%s', maskRoot);

%% ------------------ 固定模型参数（不做缺失率自适应） ------------------
lambda = 0.1;    % 稀疏正则
beta   = 0.001;  % ADMM 惩罚
% 若要网格试，可改为数组并在内层再循环

%% ------------------ 主循环：样本 × 形状 × 掩码 ------------------
for pi = 1:numel(imgInfo)
    imgName = imgInfo(pi).name;                          % e.g. '01Plain_6.tif'
    imgPath = fullfile(imgRoot, imgName);
    Xfull   = double(imread(imgPath));
    [H, W]  = size(Xfull);

    % 为该样本创建一级输出目录
    sampleStem = imgName(1:end-4);                       % 去掉 .tif
    sampleOut  = fullfile(outRoot, sampleStem);
    if ~exist(sampleOut,'dir'), mkdir(sampleOut); end

    fprintf('\n==== Sample [%d/%d]: %s ====\n', pi, numel(imgInfo), imgName);

    % 遍历每种形状的 mask 文件夹
    for si = 1:numel(shapeDirs)
        shapeName = shapeDirs(si).name;                  % 形状文件夹名（例如：'圆形mask'、'横条纹mask' 等）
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
                warning('    [skip] %s 的 mask 尺寸与图像不一致（img=%dx%d, mask=%dx%d）', ...
                        matPath, H, W, size(mask,1), size(mask,2));
                continue;
            end

            % --- 调用 Nuclear_SR_gray 做补全 ---
            admmret_L1 = Nuclear_SR_gray(Xfull, mask, lambda, beta);
            Psnr       = admmret_L1.Psnr;
            Xrecover   = admmret_L1.Xrecover;

            % --- 缺失区 SSIM（与你之前的写法一致） ---
            tem_recover = max(min(Xrecover,255),0);
            missing     = ~mask;  % 1=缺失，0=观测
            Ssim_local  = SSIM_masked_gray(Xfull, tem_recover, missing);

            % --- 结果保存 ---
            % 文件名：<样本>_NuclearSR_<形状>_<掩码无后缀>.mat
            maskStem = regexprep(matName, '\.mat$','');
            saveName = sprintf('%s_NuclearSR_%s_%s.mat', sampleStem, shapeName, maskStem);
            savePath = fullfile(shapeOut, saveName);

            % 附带记录一些元信息，便于后续汇总
            mask_shape = shapeName;           %#ok<NASGU>
            mask_file  = matName;             %#ok<NASGU>
            img_file   = imgName;             %#ok<NASGU>

            save(savePath, ...
                'Xrecover','Psnr','Ssim_local', ...
                'lambda','beta', ...
                'mask_shape','mask_file','img_file');

            fprintf('    - [%d/%d] %s | PSNR=%.2f | SSIM=%.4f\n', ...
                ki, numel(mats), maskStem, Psnr, Ssim_local);

            % 若需要可视化，请取消注释（批处理建议关闭）
            %{
            figure(1); clf;
            subplot(1,3,1); imshow(uint8(Xfull));    title('GT');
            subplot(1,3,2); imshow(mask);            title('mask (1=obs,0=miss)');
            subplot(1,3,3); imshow(uint8(Xrecover)); title(sprintf('Recon  PSNR=%.2f  SSIM=%.4f', Psnr, Ssim_local));
            drawnow;
            %}
        end
    end
end

fprintf('\n✅ 全部处理完成。结果已保存到：\n%s\n', outRoot);
