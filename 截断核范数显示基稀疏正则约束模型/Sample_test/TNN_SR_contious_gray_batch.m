%% ===============================================================
% ① 功能 | PURPOSE
%    • 读取 image_data/*.tif 灰度图  
%    • 使用对应 *.json 掩码文件构造 mask  
%    • 调用 TNN_SR_gray 做低秩图像恢复  
%    • 保存恢复结果为 .mat，同时保存为 PNG 图像
% ===============================================================

clear; clc; close all;
addpath('../Core_files');

% ---------- 读取上级目录 image_data ----------
scriptDir = pwd;
imgDir    = fullfile(fileparts(scriptDir), 'image_data');

% ---------- PNG 图像保存目录 ----------
pngSaveDir = fullfile('C:\Users\leizh\Zotero\storage\9CKKJ6PE\5.27汇报使用图片资料', ...
                      '截断核范数显示基稀疏正则约束模型图', ...
                      '连续误差统计图');
if ~exist(pngSaveDir, 'dir')
    mkdir(pngSaveDir);
end

% ---------- 扫描所有 tif ----------
imgInfo = dir(fullfile(imgDir, '*.tif'));
assert(~isempty(imgInfo), '⚠️ 未找到图像：%s', imgDir);

pic_list = {imgInfo.name};
picNum   = numel(pic_list);

% ---------- 参数 ----------
lambda = 0.1;
beta   = 0.001;
r      = 15;

for picIndex = 1:picNum
    picIndex
    imgName  = pic_list{picIndex};
    jsonName = strrep(imgName, '.tif', '.json');

    % 读取图像
    imgPath = fullfile(imgDir, imgName);
    Xfull = double(imread(imgPath));
    [sizem, sizen] = size(Xfull);

    % 掩码：读取 JSON
    jsonPath = fullfile(imgDir, jsonName);
    if ~exist(jsonPath, 'file')
        warning('⚠️ 缺失掩码文件：%s\n', jsonPath);
        continue;
    end

    fid = fopen(jsonPath); raw = fread(fid, inf); str = char(raw'); fclose(fid);
    data = jsondecode(str);
    mask = true(sizem, sizen);  % 全图初始化为观测

    for k = 1:length(data.shapes)
        shape = data.shapes(k);
        points = shape.points;
        xCoords = points(:,1);
        yCoords = points(:,2);
        polyMask = poly2mask(xCoords, yCoords, sizem, sizen);
        mask = mask & ~polyMask;
    end

    % 跑恢复
    dataName = [imgName(1:end-4), '_TNN_SR_fromMask_r_', num2str(r), '.mat'];
    dataPath = fullfile(imgDir, dataName);

    if ~exist(dataPath, 'file')
        admmret   = TNN_SR_gray(Xfull, mask, r, lambda, beta);
        Xrecover  = admmret.Xrecover;
        Psnr      = admmret.Psnr;
        pic_name = imgName;


        % 保存 .mat 结果
        save(dataPath, 'Xrecover', 'Psnr', 'lambda', 'beta', 'r', 'pic_name');

        % 展示图像
        figure;
        imshow(uint8(Xrecover));
        title(['图像: ', imgName, ', PSNR = ', num2str(Psnr)]);

        % ---------- 保存 PNG 图 ----------
        pngName = [imgName(1:end-4), '_recovered.png'];
        imwrite(uint8(Xrecover), fullfile(pngSaveDir, pngName));
    else
        fprintf('✔ 已存在：%s\n', dataPath);
    end
end
