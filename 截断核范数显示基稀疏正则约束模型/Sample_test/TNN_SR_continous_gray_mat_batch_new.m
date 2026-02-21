clear
clc
close all

addpath('../Core_files');   % 确保能找到 TNN_SR_gray 及依赖

% ------------------ 路径设置（按需修改） ------------------
imgDir   = 'C:\发表论文资料\数学优化的低秩模型\作图程序以及图像\补全使用到的16类机织物纹理图像512乘512';  % 16 张 .tif
maskRoot = 'C:\Users\leizh\Desktop\混合mask输出_随机分布_严格6pct';  % 现在：此目录下直接只有一个 .mat 掩码文件
outRoot  = 'C:\Users\leizh\Desktop\混合mask输出_随机分布_严格6pct';  % 输出根目录

if ~exist(outRoot,'dir'), mkdir(outRoot); end

% ------------------ 固定参数（不做缺失率自适应） ------------------
lambda = 0.1;
beta   = 0.001;
r      = 15;

% 是否覆盖已有结果（false=存在则跳过；true=覆盖重算）
overwrite = false;

% ------------------ 读入全部图像 ------------------
imgInfo = dir(fullfile(imgDir, '*.tif'));
assert(~isempty(imgInfo), '在图像目录下未找到任何 .tif：%s', imgDir);

% ------------------ 直接列出 maskRoot 下的 .mat（无子文件夹） ------------------
mats = dir(fullfile(maskRoot, '*.mat'));
assert(~isempty(mats), '在 maskRoot 下未找到任何 .mat：%s', maskRoot);

% ================== 主循环：逐图 × 逐 mask(.mat) ==================
for ii = 1:numel(imgInfo)
    imgName = imgInfo(ii).name;
    fprintf('\n=== [%d/%d] Image: %s ===\n', ii, numel(imgInfo), imgName);

    % 读取图像
    Igray = imread(fullfile(imgDir, imgName));
    Xfull = double(Igray);
    [H, W] = size(Xfull);

    % 为该样本创建一级输出目录
    sampleName = imgName(1:end-4);  % 去掉 .tif
    outDir1 = fullfile(outRoot, sampleName);
    if ~exist(outDir1,'dir'), mkdir(outDir1); end

    % ---- 遍历 maskRoot 目录下的每个 .mat 掩码（通常就 1 个）----
    for mk = 1:numel(mats)
        matName = mats(mk).name;
        matPath = fullfile(maskRoot, matName);

        % 二级输出目录用“掩码基名”（去后缀），保持原有层级结构
        maskBase = matName(1:end-4);
        outDir2 = fullfile(outDir1, maskBase);
        if ~exist(outDir2,'dir'), mkdir(outDir2); end

        % 结果文件名：<原图名>__<掩码名>.mat（双下划线避免歧义）
        outName = sprintf('%s__%s.mat', sampleName, maskBase);
        savePath = fullfile(outDir2, outName);

        if ~overwrite && exist(savePath, 'file')
            fprintf('    · 已存在，跳过：%s\n', outName);
            continue;
        end

        try
            % 读取掩码
            S = load(matPath);
            assert(isfield(S,'mask'), '在 %s 中未找到变量 "mask"', matPath);
            mask = S.mask;

            % 兼容：若不是 logical，转为 logical
            if ~islogical(mask)
                mask = mask ~= 0;
            end
            % 尺寸检查
            assert(isequal(size(mask), [H, W]), ...
                'mask 尺寸与图像不匹配：%s', matPath);

            % 调用 TNN_SR_gray
            t0 = tic;
            ret = TNN_SR_gray(Xfull, mask, r, lambda, beta);
            elapsed = toc(t0);

            % 兼容返回字段（有些版本带 Ssim_local）
            Psnr     = ret.Psnr;
            Xrecover = ret.Xrecover;
            if isfield(ret,'Ssim_local')
                Ssim_local = ret.Ssim_local;
            else
                Ssim_local = NaN;
            end

            % 保存结果
            save(savePath, 'Xrecover', 'Psnr', 'Ssim_local', ...
                           'lambda', 'beta', 'r', ...
                           'imgName', 'matName', 'elapsed', ...
                           '-v7.3');

            fprintf('    · 完成：%-40s  PSNR=%.2f dB  用时=%.2fs\n', outName, Psnr, elapsed);

        catch ME
            warning('    × 失败：%s  —— %s', outName, ME.message);
            % 失败也记个占位 .mat 方便追踪
            try
                errMsg = ME.message; %#ok<NASGU>
                save(savePath, 'errMsg', 'imgName', 'matName');
            catch
                % 忽略占位保存失败
            end
        end
    end
end

fprintf('\n全部处理完成。结果已保存到：\n  %s\n', outRoot);
