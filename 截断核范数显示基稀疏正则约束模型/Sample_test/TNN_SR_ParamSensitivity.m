%% ========================================================================
% 批量参数敏感性实验（TNN-SR）
% - 两种缺失方式：随机 20% 缺失；外部 .mat 连续缺失
% - 两个超参数网格：lambda_list, r_list
% - 结果组织：outRoot/<样本名>/<maskType>/<maskID>/r_<r>__lam_<lam>.mat
%   * maskType = random20_seed<seed> | contig/<子文件夹名>/<mask名>
%   * .mat 内保存：Xrecover, Psnr, Ssim_local, r, lambda, beta, imgName, maskInfo, elapsed
% 依赖：TNN_SR_gray.m 及其内部依赖（已 addpath('../Core_files')）
% ========================================================================

clear; clc; close all;
addpath('../Core_files');

%% ------------------ 路径设置（按需修改） ------------------
imgDir   = 'C:\发表论文资料\数学优化的低秩模型\作图程序以及图像\补全使用到的16类机织物纹理图像512乘512';
maskRoot = 'C:\发表论文资料\数学优化的低秩模型\作图程序以及图像\截断核范数双线性模型的参数敏感性分析\连续损失使用的mask矩阵'; % 子文件夹中 *.mat, 变量名为 mask
outRoot  = 'C:\发表论文资料\数学优化的低秩模型\作图程序以及图像\截断核范数双线性模型的参数敏感性分析';

if ~exist(outRoot,'dir'), mkdir(outRoot); end

%% ------------------ 超参数搜索范围（手动输入） --------------
% λ-列表（示例：按对数刻度）
lambda_list = [3e-1,1];
% r-列表（示例：相对维度的整数，直接给具体数值）
r_list      = [5, 8, 10, 12, 15, 20, 25];

% ADMM 惩罚参数（固定不变；如需对 β 做稳健性，另起脚本扫描）
beta        = 1e-3;

% 是否覆盖已有结果（false=存在即跳过；true=覆盖重算）
overwrite   = false;

% 随机缺失设置
missRate    = 0.20;        % 缺失占比 20%
rngSeed     = 2017;        % 随机种子（用于生成 random 20% 掩码）
maskTypeRnd = sprintf('random20_seed%d', rngSeed);

%% ------------------ 读入全部图像与全部外部 mask ------------------
imgInfo = dir(fullfile(imgDir, '*.tif'));
assert(~isempty(imgInfo), '未在图像目录找到 .tif：%s', imgDir);

% 外部 mask 根目录下的子文件夹
maskSubDirs = dir(maskRoot);
maskSubDirs = maskSubDirs([maskSubDirs.isdir] & ~ismember({maskSubDirs.name},{'.','..'}));
% 外部 mask 可能没有子文件夹也可；此时只跑随机缺失
if isempty(maskSubDirs)
    warning('外部 mask 根目录下未发现子文件夹：%s  —— 将仅运行随机 20%% 缺失实验。', maskRoot);
end

%% ------------------ 主循环：逐图像样本 ------------------
for ii = 1:numel(imgInfo)
    imgName = imgInfo(ii).name;
    sampleName = imgName(1:end-4);
    fprintf('\n=== [%d/%d] Image: %s ===\n', ii, numel(imgInfo), imgName);

    % 读取灰度图
    Xfull = double(imread(fullfile(imgDir, imgName)));
    [H, W] = size(Xfull);

    % 为该样本建立一级输出目录
    outDir_sample = fullfile(outRoot, sampleName);
    if ~exist(outDir_sample,'dir'), mkdir(outDir_sample); end

    %% =============== 模式一：随机 20% 缺失 =================
    rng(rngSeed);
    % 生成已知=1、缺失=0 的掩码（double 0/1，重要！）
    mask_rand = double(rand(H,W) > missRate);

    maskID_rnd = maskTypeRnd; % 目录名
    outDir_rnd = fullfile(outDir_sample, maskID_rnd);
    if ~exist(outDir_rnd,'dir'), mkdir(outDir_rnd); end

    % 参数网格扫描
    for rr = 1:numel(r_list)
        r = r_list(rr);
        for ll = 1:numel(lambda_list)
            lambda = lambda_list(ll);

            % 文件名：r_<r>__lam_<lamFmt>.mat
            outName = sprintf('r_%d__lam_%s.mat', r, fmt_lambda(lambda));
            savePath = fullfile(outDir_rnd, outName);

            if ~overwrite && exist(savePath,'file')
                fprintf('  · 随机20%% | 已存在，跳过：%s\n', relpath(savePath, outRoot));
                continue;
            end

            % 调用 TNN_SR_gray
            try
                t0 = tic;
                ret = TNN_SR_gray(Xfull, mask_rand, r, lambda, beta);
                elapsed = toc(t0);

                % 兼容字段（去掉 getfield 的“默认值”用法，兼容老版本 MATLAB）
                Psnr       = ret.Psnr;
                Xrecover   = ret.Xrecover;
                if isfield(ret,'Ssim_local')
                    Ssim_local = ret.Ssim_local;
                else
                    Ssim_local = NaN;
                end

                % 保存
                maskInfo = struct('type','random20', 'seed', rngSeed, 'missRate', missRate);
                save(savePath, 'Xrecover','Psnr','Ssim_local','r','lambda','beta', ...
                               'imgName','maskInfo','elapsed','-v7.3');

                fprintf('  · 随机20%% | %s  PSNR=%.2f dB  用时=%.2fs\n', outName, Psnr, elapsed);
            catch ME
                warning('  × 随机20%%失败：%s —— %s', outName, ME.message);
                try
                    errMsg = ME.message; %#ok<NASGU>
                    save(savePath, 'errMsg','r','lambda','beta','imgName');
                catch
                end
            end
        end
    end

    %% =============== 模式二：外部 mat 连续缺失 =================
    if ~isempty(maskSubDirs)
        for sd = 1:numel(maskSubDirs)
            subName = maskSubDirs(sd).name;
            subPath = fullfile(maskRoot, subName);

            mats = dir(fullfile(subPath, '*.mat'));
            if isempty(mats)
                warning('  - 子目录无 .mat：%s', subPath);
                continue;
            end
            fprintf('  - 外部mask文件夹：%s  (files: %d)\n', subName, numel(mats));

            for mk = 1:numel(mats)
                matName = mats(mk).name;
                matPath = fullfile(subPath, matName);

                % 读取 mask 变量
                try
                    S = load(matPath);
                catch
                    warning('  × 读入失败：%s', matPath); 
                    continue;
                end
                assert(isfield(S,'mask'), '在 %s 中未找到变量 "mask"', matPath);

                % 统一为 double 0/1（重要！）
                mask_contig = double(S.mask ~= 0);
                assert(isequal(size(mask_contig), [H, W]), ...
                    'mask 尺寸不匹配：%s', matPath);

                % 为该 mask 建三级目录：contig/<子文件夹>/<mask名>
                outDir_contig = fullfile(outDir_sample, 'contig', subName, matName(1:end-4));
                if ~exist(outDir_contig,'dir'), mkdir(outDir_contig); end

                % 参数网格扫描
                for rr = 1:numel(r_list)
                    r = r_list(rr);
                    for ll = 1:numel(lambda_list)
                        lambda = lambda_list(ll);

                        outName = sprintf('r_%d__lam_%s.mat', r, fmt_lambda(lambda));
                        savePath = fullfile(outDir_contig, outName);

                        if ~overwrite && exist(savePath,'file')
                            fprintf('    · 外部mask | 已存在，跳过：%s\n', relpath(savePath, outRoot));
                            continue;
                        end

                        try
                            t0 = tic;
                            ret = TNN_SR_gray(Xfull, mask_contig, r, lambda, beta);
                            elapsed = toc(t0);

                            Psnr       = ret.Psnr;
                            Xrecover   = ret.Xrecover;
                            if isfield(ret,'Ssim_local')
                                Ssim_local = ret.Ssim_local;
                            else
                                Ssim_local = NaN;
                            end

                            maskInfo = struct('type','contiguous', ...
                                              'folder', subName, 'name', matName(1:end-4));
                            save(savePath, 'Xrecover','Psnr','Ssim_local','r','lambda','beta', ...
                                           'imgName','maskInfo','elapsed','-v7.3');

                            fprintf('    · 外部mask | %-36s  PSNR=%.2f dB  用时=%.2fs\n', ...
                                    outName, Psnr, elapsed);
                        catch ME
                            warning('    × 外部mask失败：%s —— %s', outName, ME.message);
                            try
                                errMsg = ME.message; %#ok<NASGU>
                                save(savePath, 'errMsg','r','lambda','beta','imgName');
                            catch
                            end
                        end
                    end
                end
            end
        end
    end
end

fprintf('\n全部处理完成。结果已保存到：\n  %s\n', outRoot);

%% ======================== 辅助函数 =========================
function s = fmt_lambda(lam)
% 将 lambda 转为安全、紧凑的文件名片段，如 0.001 -> '1e-3'，0.03 -> '3e-2'
if lam == 0
    s = '0';
else
    expo = floor(log10(lam));
    base = lam / (10^expo);
    % 把 base 近似到 1 位或 2 位有效数字，避免 9.999e-3 这种
    base = round(base, 2);
    if abs(base - 1) < 1e-12
        s = sprintf('1e%d', expo);
    else
        % 去掉小数点
        s = regexprep(sprintf('%g', base), '\.', 'p');
        s = sprintf('%se%d', s, expo);
    end
end
end

function p = relpath(absPath, rootPath)
% 仅用于日志打印的相对路径
try
    p = erase(string(absPath), append(string(rootPath), filesep));
    p = char(p);
catch
    p = absPath;
end
end
