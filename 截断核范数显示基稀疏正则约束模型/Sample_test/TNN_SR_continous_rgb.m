% This file demonstrates how to call the TNN-SR algorithm 
% to recover images with text masks

% Parameters of TNN-SR:
% R: r parameter in the defintion of the truncated nuclear norm
% lambda: regularizer parameter in the objective function
% beta: penalty parameter in the argumented Lagrangian funciton

% References:
% J. Dong, Z. Xue, J. Guan, Z. Han, and W. Wang,
% "Low Rank Matrix Completion Using Truncated Nuclear Norm and Sparse Regularizer,"
% submitted to Signal Processing: Image Communication, March 2018.
%
% Written by Jing Dong, version 1.0                                    
%
% If you have any questions or comments regarding this package, or if you want to 
% report any bugs or unexpected error messages, please send an e-mail to
% jingdong@njtech.edu.cn
%         
% Copyright 2018 J. Dong, Z. Xue, J. Guan, Z. Han, and W. Wang
% 
% This software is a free software distributed under the terms of the GNU 
% Public License version 3 (http://www.gnu.org/licenses/gpl.txt). You can 
% redistribute it and/or modify it under the terms of this licence, for 
% personal and non-commercial use and research purpose. 

clear
clc
close all

addpath('../Core_files');

% 指定文件路径（请根据实际路径修改）
fileDir = 'C:\Low rank SLRTI\image_data';
imgName = 're7.jpg'; % 指定图像文件名
jsonName = strrep(imgName, '.jpg', '.json');

% 读取彩色图像
imgPath = fullfile(fileDir, imgName);
Irgb = imread(imgPath);
Xfull = double(Irgb);  % 转 double，保持三通道
[sizem, sizen, ~] = size(Xfull);

% 读取 JSON 文件并提取 polygon 顶点
jsonPath = fullfile(fileDir, jsonName);
fid = fopen(jsonPath);
raw = fread(fid, inf);
str = char(raw');
fclose(fid);
data = jsondecode(str);

% 初始化掩码，全为 true（表示完整区域）
mask2D = true(sizem, sizen);

% 遍历每一个多边形 shape
for k = 1:length(data.shapes)
    shape = data.shapes(k);
    points = shape.points;
    xCoords = points(:,1);
    yCoords = points(:,2);
    polyMask = poly2mask(xCoords, yCoords, sizem, sizen);
    mask2D = mask2D & ~polyMask;
end

% 将 2D 掩码复制成 3 通道
mask = repmat(mask2D, [1, 1, 3]);

% 可视化 mask 和图像
figure;
subplot(1,2,1);
imshow(uint8(Xfull)); title('原始图像');
subplot(1,2,2);
imshow(mask2D); title('生成的掩码（1=有效区域，0=缺失）');

lambda_set = 0.1;




[sizem, sizen,~] = size(Xfull);


    
                       
% TNN-SR
for lambda = lambda_set
    beta = 0.001;
    r = 15;
    admmret_L1 = TNN_SR(Xfull, mask, r, lambda, beta);
    Psnr = admmret_L1.Psnr;
    Xrecover = admmret_L1.Xrecover;
    
    % show recovered images
    figure;
    imshow(uint8(Xrecover));
    title(['PSNR=', num2str(Psnr)]);
end
