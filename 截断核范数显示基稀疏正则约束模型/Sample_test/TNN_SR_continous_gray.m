clear
clc
close all


% 指定文件路径（请根据实际路径修改）
fileDir = 'C:\发表论文资料\数学优化的低秩模型\作图程序以及图像\真实疵点纹理补全图像';
imgName = '1.tif'; % 指定图像文件名
jsonName = strrep(imgName, '.tif', '.json');

% 读取图像
imgPath = fullfile(fileDir, imgName);
Igray = imread(fullfile(fileDir, imgName));  % 读取单通道图像
Xfull = double(Igray);                       % 转为 double 类型
[sizem, sizen] = size(Xfull);               % 获取尺寸（无第三维）


% 读取 JSON 文件并提取 polygon 顶点
jsonPath = fullfile(fileDir, jsonName);
fid = fopen(jsonPath);
raw = fread(fid, inf);
str = char(raw');
fclose(fid);
data = jsondecode(str);
% 初始化掩码，全为 true（表示完整区域）
mask = true(sizem, sizen);

addpath('../Core_files');


% 遍历每一个多边形 shape
for k = 1:length(data.shapes)
    shape = data.shapes(k);
    points = shape.points;
    xCoords = points(:,1);
    yCoords = points(:,2);
    polyMask = poly2mask(xCoords, yCoords, sizem, sizen);
    mask = mask & ~polyMask;
end



% 可视化 mask 和图像
figure;
subplot(1,2,1);
imshow(uint8(Xfull)); title('原始图像');
subplot(1,2,2);
imshow(mask); title('生成的掩码（1=有效区域，0=缺失）');

lambda_set = 0.1;




[sizem, sizen,~] = size(Xfull);



%addpath('C:\TNN-SR-textile\TNN-SR_code\Core_files');    
                       
% TNN-SR
for lambda = lambda_set
    beta = 0.001;
    r = 15;
    admmret_L1 = TNN_SR_gray(Xfull, mask, r, lambda, beta);
    Psnr = admmret_L1.Psnr;
    Xrecover = admmret_L1.Xrecover;
    
    % show recovered images
    figure;
    imshow(uint8(Xrecover));
    %title(['PSNR=', num2str(Psnr)]);
end



