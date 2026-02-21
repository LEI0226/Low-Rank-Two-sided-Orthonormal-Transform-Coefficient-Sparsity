%% ===============================================================
% 批处理：多图片 × 多 mask（连续损失）→ Sp_lp 恢复 + 结果落盘
%
% 输入：
%   imgRoot  : 多张 *.tif 灰度图像
%   maskRoot : 多个形状子文件夹，每个文件夹内若干 *.mat
%              （变量名必须为 mask，logical 或可转换为 logical，1=观测，0=缺失）
%   outRoot  : 输出根目录（按“样本/形状/结果文件.mat”组织）
%
% 模型（Sp-lp, ICDM 2012）：
%   Xrecover = Sp_lp(mask_image, mask, gamma, p, maxIter, tol)
%     - mask_image = Xfull .* mask  （缺失处置 0）
%     - mask       = 1=观测, 0=缺失
%
% 指标（仅缺失区）：
%   Psnr_missing（缺失区 PSNR）
%   Ssim_missing（缺失区 SSIM，使用 SSIM_masked_gray；若缺失则置 NaN）
%
% 固定超参数（按你的要求）：
%   tol     = 1e-4;
%   maxIter = 300;
%   gamma   = 1;
%   p       = 0.1;
%
% 依赖：
%   - Sp_lp.m（你的核心求解器）
%   - SSIM_masked_gray.m（若要算 SSIM）
%   - 本脚本自带 PSNR_masked_gray_local（无需额外 PSNR.m）
% ===============================================================

clear; clc; close all;

addpath('Core_files');   % 若 SSIM_masked_gray/Sp_lp 在别处，请改为你的实际路径
% addpath('...Sp_lp所在目录...');

%% ------------------ 路径设置（请根据实际情况核对） ------------------
imgRoot  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\Schatten-p\Sp_lp\image_data';
maskRoot = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\Schatten-p\Sp_lp\MASK';
outRoot  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\Schatten-p\Sp_lp\mask损失';

if ~exist(outRoot,'dir'), mkdir(outRoot); end

%% ------------------ 固定 Sp-lp 超参数（不做缺失率自适应） ------------------
tol     = 1e-4;
maxIter = 300;
gamma   = 1;
p       = 0.1;

%% ------------------ 扫描图像与掩码形状 ------------------
imgInfo = dir(fullfile(imgRoot, '*.tif'));
assert(~isempty(imgInfo), '图像目录下未找到任何 .tif：%s', imgRoot);

shapeDirsAll = dir(maskRoot);
isShapeDir   = [shapeDirsAll.isdir] & ~ismember({shapeDirsAll.name},{'.','..'});
shapeDirs    = shapeDirsAll(isShapeDir);
assert(~isempty(shapeDirs), '掩码根目录下未找到任何形状子文件夹：%s', maskRoot);

%% ------------------ 主循环：样本 × 形状 × 掩码 ------------------
for pi = 1:numel(imgInfo)
    imgName = imgInfo(pi).name;
    imgPath = fullfile(imgRoot, imgName);

    Xraw = imread(imgPath);
    if ndims(Xraw) == 3
        Xraw = rgb2gray(Xraw);
    end
    Xfull = double(Xraw);
    [H, W] = size(Xfull);

    % 为该样本创建一级输出目录
    sampleStem = imgName(1:end-4);
    sampleOut  = fullfile(outRoot, sampleStem);
    if ~exist(sampleOut,'dir'), mkdir(sampleOut); end

    fprintf('\n==== Sample [%d/%d]: %s ====\n', pi, numel(imgInfo), imgName);

    % 遍历每种形状 mask 文件夹
    for si = 1:numel(shapeDirs)
        shapeName = shapeDirs(si).name;
        shapePath = fullfile(maskRoot, shapeName);

        % 为该形状创建二级输出目录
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

            % --- 读取 mask（要求 1=观测, 0=缺失） ---
            S = load(matPath);
            if ~isfield(S,'mask')
                warning('    [skip] %s 缺少变量 mask', matPath);
                continue;
            end
            mask = S.mask;

            % 容错：允许 0/1 double 或 logical；统一转成 logical
            if ~islogical(mask)
                if isnumeric(mask) || islogical(mask)
                    mask = (mask ~= 0);
                else
                    warning('    [skip] %s 的 mask 类型不可用', matPath);
                    continue;
                end
            end

            if ~isequal(size(mask), [H, W])
                warning('    [skip] %s 的 mask 尺寸与图像不一致（img=%dx%d, mask=%dx%d）', ...
                        matPath, H, W, size(mask,1), size(mask,2));
                continue;
            end

            % --- 输出文件名 ---
            maskStem = regexprep(matName, '\.mat$','');
            saveName = sprintf('%s_Sp-lp_%s_%s.mat', sampleStem, shapeName, maskStem);
            savePath = fullfile(shapeOut, saveName);

            if exist(savePath, 'file')
                % 已存在则跳过（避免重复计算）
                continue;
            end

            % --- 构造 Sp_lp 输入：mask_image（缺失处为 0） ---
            mask_image = Xfull .* double(mask);

            % --- 调用 Sp_lp 做补全 ---
            Xrecover = Sp_lp(mask_image, double(mask), gamma, p, maxIter, tol);

            % --- 只在缺失区计算指标 ---
            Xrecover_clip = max(min(Xrecover,255),0);
            missing       = ~mask;          % 1=缺失, 0=观测
            missingRate   = mean(missing(:));

            Psnr_missing = PSNR_masked_gray_local(Xfull, Xrecover_clip, missing, 255);

            if exist('SSIM_masked_gray', 'file') == 2
                Ssim_missing = SSIM_masked_gray(Xfull, Xrecover_clip, missing);
            else
                Ssim_missing = NaN;
            end

            % --- 保存结果与元信息 ---
            mask_shape = shapeName; %#ok<NASGU>
            mask_file  = matName;   %#ok<NASGU>
            img_file   = imgName;   %#ok<NASGU>

            save(savePath, ...
                'Xrecover','Psnr_missing','Ssim_missing', ...
                'gamma','p','maxIter','tol', ...
                'missingRate', ...
                'mask_shape','mask_file','img_file');

            fprintf('    - [%d/%d] %s | miss=%.2f%% | PSNR=%.2f | SSIM=%.4f\n', ...
                ki, numel(mats), maskStem, 100*missingRate, Psnr_missing, Ssim_missing);

            % 若需要可视化（批处理建议关闭），取消注释即可
            %{
            figure(1); clf;
            subplot(1,3,1); imshow(uint8(Xfull));        title('GT');
            subplot(1,3,2); imshow(mask);                title('mask (1=obs,0=miss)');
            subplot(1,3,3); imshow(uint8(Xrecover_clip));title(sprintf('Sp-lp  PSNR=%.2f  SSIM=%.4f', Psnr_missing, Ssim_missing));
            drawnow;
            %}
        end
    end
end

fprintf('\n✅ 全部处理完成。结果已保存到：\n%s\n', outRoot);

%% --------------------- 局部函数：缺失区 PSNR ---------------------
function psnr_val = PSNR_masked_gray_local(ref, rec, missingMask, peakVal)
% 仅在 missingMask==1 的区域计算 PSNR
% ref, rec: double, same size
% missingMask: logical/double, 1=缺失区, 0=观测区
% peakVal: 255

    idx = (missingMask ~= 0);
    if ~any(idx(:))
        psnr_val = NaN;
        return;
    end

    diff = ref(idx) - rec(idx);
    mse = mean(diff(:).^2);

    if mse <= 0
        psnr_val = inf;
    else
        psnr_val = 10 * log10((peakVal^2) / mse);
    end
end
