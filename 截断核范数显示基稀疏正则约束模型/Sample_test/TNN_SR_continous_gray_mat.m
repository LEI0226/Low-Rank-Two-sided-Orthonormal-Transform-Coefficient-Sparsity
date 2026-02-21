clear
clc
close all

% ------------------ 指定文件路径（请根据实际路径修改） ------------------
imgDir  = 'C:\发表论文资料\数学优化的低秩模型\作图程序以及图像\补全使用到的16类机织物纹理图像512乘512'; % 图像路径
maskDir = 'C:\Users\leizh\Desktop\连续损失6%损失效果';  % 掩码路径

imgName = '13Honeycomb_21.tif';             % 指定图像文件名
matName = 'mask_polygon_512x512_005.mat';  % 掩码文件名（需要 .mat 后缀）

% ------------------ 读取图像 ------------------
imgPath = fullfile(imgDir, imgName);
Igray   = imread(imgPath);          % 读取单通道图像
Xfull   = double(Igray);            % 转为 double 类型
[sizem, sizen] = size(Xfull);       % 获取尺寸

addpath('../Core_files');

% ------------------ 读取 mask（1=观测，0=缺失） ------------------
matPath = fullfile(maskDir, matName);
S = load(matPath);
assert(isfield(S,'mask'), '在 %s 中未找到变量 "mask"', matPath);
mask = S.mask;
assert(islogical(mask), 'mask 必须为 logical 类型');
assert(isequal(size(mask), [sizem, sizen]), 'mask 尺寸与图像不匹配');

% ------------------ 可视化 ------------------
figure;
subplot(1,2,1); imshow(uint8(Xfull)); title('原始图像');
subplot(1,2,2); imshow(mask);        title('掩码（1=观测，0=缺失）');

% ===== 固定参数（不做缺失率自适应）=====
lambda = 0.1;
beta   = 0.001;
r      = 15;

% ------------------ 调用 TNN_SR_gray ------------------
admmret_L1 = TNN_SR_gray(Xfull, mask, r, lambda, beta);
Psnr       = admmret_L1.Psnr;
Xrecover   = admmret_L1.Xrecover;

% ------------------ 显示恢复结果 ------------------
figure;
imshow(uint8(Xrecover));
title(sprintf('PSNR=%.2f dB  |  \\lambda=%.3f', Psnr, lambda));
