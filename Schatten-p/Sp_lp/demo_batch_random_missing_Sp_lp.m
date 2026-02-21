%% ------------------------------------------------------------
%  《批量随机缺失 + Sp-lp（Schatten-p + l_p）鲁棒矩阵补全实验脚本》
%
%  ✦ 实验目的
%    对「imgDir」文件夹中的 *全部* 灰度机织物纹理（*.tif）
%    逐张进行 9 档随机像素缺失（noiseLevel=1..9），并用
%    【Sp-lp：联合 Schatten-$p$ 与 $\ell_p$ 最小化】模型恢复，
%    统计缺失区 PSNR/SSIM，保存 .mat 结果（按样本建子文件夹）。
%
%  ✦ Sp-lp 求解器接口（必须已在 MATLAB 路径中）
%    Xrec = Sp_lp(mask_image, mask, gamma, p, maxIter, tol)
%      - mask_image: 采样图像（缺失处为 0）
%      - mask:       采样集合（观测=1，缺失=0）
%
%  ✦ 本脚本固定超参数（按你的要求）
%    tol     = 1e-4;
%    maxIter = 300;
%    gamma   = 1;
%    p       = 0.1;
%
%  ✦ 随机缺失方式（修正后：你要求的映射）
%    rng(2017); ind0 ∈ {0,...,9}
%    noiseLevel=1 -> 缺失率10%，noiseLevel=9 -> 缺失率90%
%
%  ✦ 输出文件（每张图 × 9 档）
%    <原图名>_Sp-lp-randomMask_noiseLevel_<k>.mat
%    内含：Xrecover, Psnr_missing, Ssim_missing, gamma, p, maxIter, tol,
%          noiseLevel, missingRate, pic_name
%
%  ✦ 运行环境
%    MATLAB R2017a+（脚本末尾包含局部函数）
% ------------------------------------------------------------

clear; clc; close all;

% ========== 路径设置 ==========
addpath('Core_files');  % 若 SSIM_masked_gray 等在此处
% 若 Sp_lp.m 不在 Core_files，请额外 addpath 到其所在目录，例如：
% addpath('../Core_files/Sp_lp_solver');

imgDir = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\Schatten-p\Sp_lp\image_data';  % 输入图像目录
outDir = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\Schatten-p\Sp_lp\Sp-lp随机损失补全实验';      % 输出结果根目录
if ~exist(outDir, 'dir'); mkdir(outDir); end

% ========== 固定超参数（按要求） ==========
tol     = 1e-4;
maxIter = 300;
gamma   = 1;
p       = 0.1;

% ========== 读取所有 tif ==========
imgInfo = dir(fullfile(imgDir, '*.tif'));
assert(~isempty(imgInfo), '⚠️ imgDir 文件夹内未找到任何 .tif 图像');
pic_list = {imgInfo.name};
picNum   = numel(pic_list);

for picIndex = 1:picNum
    picIndex
    pic_name = pic_list{picIndex};

    % ---------- 读图 & 灰度化 ----------
    Xraw = imread(fullfile(imgDir, pic_name));
    if ndims(Xraw) == 3
        Xraw = rgb2gray(Xraw);
    end
    Xfull = double(Xraw);
    [sizem, sizen] = size(Xfull);

    % ---------- 固定随机掩码基底（与示例一致：每张图都 rng(2017)） ----------
    rng(2017);
    ind0 = randi(10, sizem, sizen) - 1;   % 0..9

    for noiseLevel = 1:9
        noiseLevel

        % ======================= 关键修改：noiseLevel -> 缺失率映射 =======================
        % 你要求：noiseLevel=1 -> 缺失10%，noiseLevel=9 -> 缺失90%
        % 因此：观测率 = 1 - noiseLevel/10
        thr = 10 - noiseLevel;        % thr=9..1
        ind = (ind0 < thr);           % ind: 观测=1，缺失=0
        missing = 1 - ind;            % missing: 缺失=1
        missingRate = noiseLevel/10;  % 缺失率：0.1..0.9
        % =============================================================================

        % 采样图像：缺失处为 0
        mask_image = Xfull .* ind;

        % ---------- 保存路径：每个样本建子文件夹 ----------
        dataName = [pic_name(1:end-4), '_Sp-lp-randomMask_noiseLevel_', num2str(noiseLevel), '.mat'];
        sampleFolder = pic_name(1:end-4);
        sampleDir = fullfile(outDir, sampleFolder);
        if ~exist(sampleDir, 'dir'); mkdir(sampleDir); end
        savePath = fullfile(sampleDir, dataName);

        if ~exist(savePath, 'file')
            % ========== 调用 Sp_lp 求解器 ==========
            Xrecover = Sp_lp(mask_image, ind, gamma, p, maxIter, tol);

            % ---------- 裁剪到有效灰度范围 ----------
            Xrecover_clip = max(min(Xrecover, 255), 0);

            % ========== 指标：仅缺失区 PSNR / SSIM ==========
            Psnr_missing = PSNR_masked_gray_local(Xfull, Xrecover_clip, missing, 255);

            if exist('SSIM_masked_gray', 'file') == 2
                Ssim_missing = SSIM_masked_gray(Xfull, Xrecover_clip, missing);
            else
                Ssim_missing = NaN;  % 若你未添加 SSIM_masked_gray.m
            end

            save(savePath, ...
                'Xrecover', 'Psnr_missing', 'Ssim_missing', ...
                'gamma', 'p', 'maxIter', 'tol', ...
                'noiseLevel', 'missingRate', 'pic_name');

            % ---------- 可视化（需要就取消注释） ----------
            % figure;
            % imshow(uint8(Xrecover_clip));
            % title(['Sp-lp | noiseLevel=', num2str(noiseLevel), ...
            %        ' | missingRate=', num2str(missingRate), ...
            %        ' | PSNR(miss)=', num2str(Psnr_missing), ...
            %        ' | SSIM(miss)=', num2str(Ssim_missing)]);
            % drawnow;
        end
    end
end

%% --------------------- 局部函数：缺失区 PSNR ---------------------
function psnr_val = PSNR_masked_gray_local(ref, rec, missingMask, peakVal)
% 仅在 missingMask==1 的区域计算 PSNR
% ref, rec: double, same size
% missingMask: 1=缺失区, 0=观测区
% peakVal: 例如 255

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
