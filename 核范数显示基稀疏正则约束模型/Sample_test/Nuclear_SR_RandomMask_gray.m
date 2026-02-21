%% ------------------------------------------------------------
%  《批量随机缺失 + 低秩补全实验脚本》—— 备注（详细功能说明）
%
%  ✦ 实验目的
%    对「image_data」文件夹中的 *全部* 灰度机织物纹理（*.tif）
%    逐张进行 9 档随机像素缺失（10 %~90 %），并用
%    【核范数-双线性显示基 + ℓ1 稀疏】模型恢复，
%    统计 PSNR、保存 .mat 结果，并弹窗展示重建效果。
%
%  ✦ 目录结构（相对路径，便于整体迁移）
%    ├─ Core_files/                 ← 低秩算法核心函数
%    ├─ image_data/                 ← 原始 *.tif 灰度图
%    └─ Sample_test/ current script ← 本脚本
%
%  ✦ 主要流程
%    1) 读取  image_data/*.tif  ➜ 生成 pic_list
%    2) 对每张图：
%       · 固定 rng(2017)    → ind0 ∈ {0,…,9}
%       · 9 次循环 noiseLevel = 1:9
%         ◦ 掩码：ind = (ind0 < noiseLevel)
%           → 缺失率 = 1 – noiseLevel/10
%         ◦ 调用 Nuclear_SR_gray(图, 掩码, λ=0.1, β=0.001)
%         ◦ 结果结构体 →  {Xrecover, PSNR}
%         ◦ 文件名： <原图名>_Nuclear-SR-randomMask_noiseLevel_<k>.mat
%         ◦ 若文件已存在则跳过（避免重复计算）
%         ◦ figure+imshow 即时展示恢复与 PSNR
%
%  ✦ 可调超参
%    lambda … ℓ1 稀疏正则；beta … ADMM 惩罚；rng 种子
%
%  ✦ 生成文件
%    每张图 × 9 档 → N×9 个 .mat 文件保存在 Sample_test 目录
%    内含：Xrecover，Psnr，lambda，beta，noiseLevel，pic_name
%
%  ✦ 依赖函数
%    ▸ Nuclear_SR_gray.m        （灰度低秩补全接口）
%      ▸ admmAXB_L1_nuclear.m   （ADMM 优化器）
%      ▸ PSNR.m                 （评价指标）
%      ▸ dct_orthobasis.m       （正交 DCT 基）
%
%  ✦ 输出
%    · 可视化：每次恢复弹出窗口显示结果与 PSNR
%    · 数据：.mat 文件便于后续绘图或统计分析
%
%  ✦ 运行环境
%    MATLAB R2017a+；须确保 Core_files 已 addpath
%
%  ✦ 作者 / 日期
%    <东华大学 纺织学院 张磊>   2025-05-24
% ------------------------------------------------------------



clear
clc
close all
addpath('../Core_files');   

% ---------- 读入上级目录 image_data 内所有 tif 图像 ----------
% 当前脚本所在路径（Sample_test）
scriptDir = pwd;

% 拼出上级目录下 image_data 的路径
% （改为与示例一致的“手动指定读写路径”的方式）
imgDir = 'C:\发表论文资料\数学优化的低秩模型\作图程序以及图像\补全使用到的16类机织物纹理图像512乘512';  % 输入图像目录
outDir = 'C:\发表论文资料\数学优化的低秩模型\作图程序以及图像\随机损失补全效果\核范数联合先验模型随机损失补全实验'; % 输出结果根目录
if ~exist(outDir, 'dir'); mkdir(outDir); end

% 读取 image_data 中所有 .tif 文件
imgInfo  = dir(fullfile(imgDir, '*.tif'));
assert(~isempty(imgInfo), '⚠️ image_data 文件夹内未找到任何 .tif 图像');

% 生成图像文件名列表与图像数量
pic_list = {imgInfo.name};
picNum   = numel(pic_list);


for picIndex = 1:picNum
    picIndex
    pic_name = pic_list{picIndex};
    
    Xfull = double(imread(fullfile(imgDir, pic_name)));
    
    [sizem, sizen,~] = size(Xfull);
    
    rng(2017);
    ind0 = randi(10, sizem, sizen);
    ind0 = ind0-1;
    
    lambda = 0.1;
    beta = 0.001;
    
    for noiseLevel = 1:9
        noiseLevel
        ind = (ind0 < noiseLevel);
        %  Nuclear-SR-randomMask_gray        
        dataNameL1 = [pic_name(1:end-4), '_Nuclear-SR-randomMask_noiseLevel_', num2str(noiseLevel), '.mat'];
        
        % === 保存方式改为：在 outDir 下为每个样本建子文件夹，按 <原图名> 保存不同 noiseLevel 的结果 ===
        sampleFolder = [pic_name(1:end-4)];              % 子文件夹名（按样本名）
        sampleDir = fullfile(outDir, sampleFolder);       % 子文件夹完整路径
        if ~exist(sampleDir, 'dir'); mkdir(sampleDir); end
        savePath = fullfile(sampleDir, dataNameL1);       % 保存到样本子目录

        if ~exist(savePath, 'file')            
            admmret_L1 = Nuclear_SR_gray(Xfull, ind, lambda, beta);          
            Psnr = admmret_L1.Psnr;
            Xrecover = admmret_L1.Xrecover;

            % ====== 新增：补全区域 SSIM（局部映射均值，仅缺失区） ======
            tem_recover = max(min(Xrecover,255),0);
            missing = ones(size(ind)) - ind;
            Ssim_local = SSIM_masked_gray(Xfull, tem_recover, missing);

            save(savePath, 'Xrecover','Psnr','Ssim_local', 'lambda', 'beta', 'noiseLevel', 'pic_name');
        
            % show recovered images
%             figure;%figure(n);  % 如果没有指定 n，则自动创建一个新的窗口
%             imshow(uint8(Xrecover));
%             title(['noiseLevel=', num2str(noiseLevel), ',PSNR=', num2str(Psnr)]);
        end             
    end
end
