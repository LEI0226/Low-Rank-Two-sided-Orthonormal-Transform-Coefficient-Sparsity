%% ===============================================================
% ① 功能 | PURPOSE
%    • 批量实验驱动脚本  
%    • 对 image_data/*.tif 灰度图做 9 档随机像素缺失(10%~90%)  
%    • 调用 TNN_SR_gray 进行截断核范数-L1 低秩恢复  
%    • 保存 .mat 结果并即时弹窗显示 PSNR
%
% ② 输入 / 输出
%    • 输入 : image_data 目录下全部 *.tif 原图
%    • 可调 : lambda = 0.1 , beta = 0.001 , rng(2017)
%    • 输出 : 每图×9档 → <原图>_TNN_SR_noiseLevel_k_r_15.mat  
%             字段 {Xrecover,Psnr,lambda,beta,r,noiseLevel,pic_name}
%             同时 figure 窗口展示恢复效果
%
% ③ 依赖 / 调用
%    └─ TNN_SR_gray.m      (灰度截断核范数恢复接口)
%       └─ TNN_admmAXB_L1.m(ADMM 优化器)
%       └─ PSNR.m
%       └─ dct_orthobasis.m
% ===============================================================


%% ===============================================================
% 批量实验驱动脚本（TNN-SR）
% 输入路径和输出路径均手动指定
% ===============================================================

clear
clc
close all
addpath('../Core_files');   

% ---------- 自定义输入/输出路径 ----------
% 输入图像目录
imgDir = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\截断核范数显示基稀疏正则约束模型\image_data';      % 这里换成你的原始图像路径
% 输出结果目录
outDir = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\截断核范数显示基稀疏正则约束模型\output';  % 这里换成你想保存结果的路径
if ~exist(outDir,'dir')
    mkdir(outDir);
end

% ---------- 读取图像 ----------
imgInfo  = dir(fullfile(imgDir, '*.tif'));
assert(~isempty(imgInfo), '⚠️ image_data 文件夹内未找到任何 .tif 图像');

pic_list = {imgInfo.name};
picNum   = numel(pic_list);

% ---------- 批量处理 ----------
for picIndex = 1:picNum
    picIndex
    pic_name = pic_list{picIndex};
    
    Xfull = double(imread(fullfile(imgDir, pic_name)));
    
    [sizem, sizen,~] = size(Xfull);
    
    rng(2017);
    ind0 = randi(10, sizem, sizen);
    ind0 = ind0-1;
    
    lambda = 0.1;
    beta   = 0.001;
    r      = 15;
    
    for noiseLevel = 1:9
        noiseLevel
        ind = (ind0 < noiseLevel);
        
        % TNN-SR        
        dataNameL1 = [pic_name(1:end-4), '_TNN_SR_noiseLevel_', num2str(noiseLevel),...
            '_r_', num2str(r), '.mat'];
        
        % === 修改处：为每个样本在 outDir 下创建独立文件夹，并将不同 noiseLevel 的结果保存在该文件夹中 ===
        sampleFolder = [pic_name(1:end-4), '_r_', num2str(r)];   % 子文件夹名
        sampleDir = fullfile(outDir, sampleFolder);              % 子文件夹完整路径
        if ~exist(sampleDir, 'dir')
            mkdir(sampleDir);
        end
        savePath = fullfile(sampleDir, dataNameL1);              % 保存到“样本专属”子目录
        
        if ~exist(savePath, 'file')            
            admmret_L1 = TNN_SR_gray(Xfull, ind, r, lambda, beta);            
            Psnr = admmret_L1.Psnr;
            Xrecover = admmret_L1.Xrecover;
            Ssim_local = admmret_L1.Ssim_local;
            save(savePath, 'Xrecover','Psnr', 'Ssim_local','lambda', 'beta', 'r', 'noiseLevel', 'pic_name');
        
            % show recovered images
%             figure;
%             imshow(uint8(Xrecover));
%             title(['noiseLevel=', num2str(noiseLevel), ',PSNR=', num2str(Psnr)]);
        end             
    end
end
