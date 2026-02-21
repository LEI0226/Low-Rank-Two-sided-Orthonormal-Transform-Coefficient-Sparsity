%% ===============================================================
% 批处理：多图片 × 多 mask（结构化/连续损失）→ IRNN 补全 + 结果落盘（Gray）
%
% 目录结构：
%   图像根(imgRoot)
%       ├─ 16个 *.tif
%   掩码根(maskRoot)
%       ├─ 形状A（文件夹）
%       │    ├─ *.mat（每个内含 logical mask，1=观测，0=缺失）
%       ├─ 形状B（文件夹）
%       ├─ 形状C（文件夹）
%       └─ 形状D（文件夹）
%   输出根(outRoot)
%       ├─ <样本名>（一级）
%       │    ├─ <形状A>（二级）
%       │    │    ├─ <样本名>_IRNN_<形状A>_<掩码文件名去后缀>.mat
%       │    └─ <形状B> ...
%
% 关键：
%   - mask .mat 必须含变量 mask（logical / 数值均可；会强制转 logical）
%     约定：mask=1 观测，mask=0 缺失
%   - IRNN 在归一化域 [0,1] 上运行：0~255 -> 归一化 -> 补全 -> 映射回 0~255 保存
%   - 指标仅在缺失区（missing=~mask）计算：PSNR.m / SSIM_masked_gray.m
%
% 依赖（确保在路径内）：
%   IRNN.m
%   opRestriction.m
%   nonconvex_funs/*.m（lp_sg / scad_sg / logarithm_sg / mcp_sg / etp_sg）
%   PSNR.m（第三参 missing，1=缺失）
%   SSIM_masked_gray.m（第三参 missing，1=缺失）
%% ===============================================================

clear; clc; close all;

%% ------------------ 路径：把工程根递归加入（推荐） ------------------
thisFile = mfilename('fullpath');
[thisDir,~,~] = fileparts(thisFile);
addpath(genpath(thisDir));   % 覆盖：IRNN / nonconvex_funs / Core_files 等

%% ------------------ 路径设置（请核对） ------------------
imgRoot  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\IRNN（Iteratively Reweighted Nuclear Norm）\Iteratively-Reweighted-Nuclear-Norm-Minimization\image_data';
maskRoot = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\IRNN（Iteratively Reweighted Nuclear Norm）\Iteratively-Reweighted-Nuclear-Norm-Minimization\MASK';
outRoot  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\IRNN（Iteratively Reweighted Nuclear Norm）\Iteratively-Reweighted-Nuclear-Norm-Minimization\IRNN'; % 输出根

if ~exist(outRoot,'dir'), mkdir(outRoot); end

%% ------------------ 扫描图像与掩码形状 ------------------
imgInfo = dir(fullfile(imgRoot, '*.tif'));
assert(~isempty(imgInfo), '图像目录下未找到任何 .tif：%s', imgRoot);

shapeDirsAll = dir(maskRoot);
isShapeDir   = [shapeDirsAll.isdir] & ~ismember({shapeDirsAll.name},{'.','..'});
shapeDirs    = shapeDirsAll(isShapeDir);
assert(~isempty(shapeDirs), '掩码根目录下未找到任何形状子文件夹：%s', maskRoot);

%% ------------------ IRNN 固定超参数（与官方 demo 风格一致） ------------------
fun   = 'lp';      % 'lp' / 'scad' / 'logarithm' / 'mcp' / 'etp'
gamma = 0.35;      % lp: 0<p<1
lambda_rho   = 0.5;
lambdaScale  = 1000;
tol          = 1e-5;     % IRNN 内部停止准则（如果 IRNN.m 支持第9参）

% 检查 *_sg 是否存在（避免再出现 lp_sg 找不到）
sgName = [fun '_sg'];
assert(exist(sgName,'file')==2, '❌ 未找到 %s.m，请检查 nonconvex_funs 是否已加入路径。', sgName);

%% ------------------ 其它选项 ------------------
saveRecon   = true;     % true: 保存 Xrecover / Xrecover01
showFigures = false;    % true: 批处理中不建议开启
maxIter = NaN;          % 仅记录
eps_rec = NaN;          % 仅记录（对齐你的保存风格）

%% ------------------ 主循环：样本 × 形状 × 掩码 ------------------
for pi = 1:numel(imgInfo)
    imgName = imgInfo(pi).name;
    imgPath = fullfile(imgRoot, imgName);

    % --- 读图（若 RGB 则转灰度） ---
    I = imread(imgPath);
    if ndims(I) == 3
        I = rgb2gray(I);
    end
    Xfull0 = double(I);                 % 0..255
    [H, W] = size(Xfull0);

    % --- 归一化到 [0,1]（min-max，更稳） ---
    xm = min(Xfull0(:));
    Xshift = Xfull0 - xm;
    s = max(Xshift(:));
    if s > 0
        Xfull01 = Xshift / s;           % in [0,1]
    else
        Xfull01 = zeros(size(Xfull0));  % 常值图
    end

    % 一级输出目录：<样本名>
    sampleStem = imgName(1:end-4);
    sampleOut  = fullfile(outRoot, sampleStem);
    if ~exist(sampleOut,'dir'), mkdir(sampleOut); end

    fprintf('\n==== Sample [%d/%d]: %s ====\n', pi, numel(imgInfo), imgName);

    % 遍历每种形状文件夹
    for si = 1:numel(shapeDirs)
        shapeName = shapeDirs(si).name;
        shapePath = fullfile(maskRoot, shapeName);

        % 二级输出目录：<样本名>/<形状名>
        shapeOut = fullfile(sampleOut, shapeName);
        if ~exist(shapeOut,'dir'), mkdir(shapeOut); end

        mats = dir(fullfile(shapePath, '*.mat'));
        if isempty(mats)
            warning('形状文件夹无 .mat：%s（跳过）', shapePath);
            continue;
        end

        fprintf('  ▸ Shape: %s | masks = %d\n', shapeName, numel(mats));

        for ki = 1:numel(mats)
            matName = mats(ki).name;
            matPath = fullfile(mats(ki).folder, matName);

            % --- 读取 mask（要求变量名 mask） ---
            S = load(matPath);
            if ~isfield(S,'mask')
                warning('    [skip] %s 缺少变量 mask', matPath);
                continue;
            end
            mask = S.mask;

            % 强制转 logical：1=观测，0=缺失
            if ~islogical(mask)
                mask = logical(mask);
            end
            if ~isequal(size(mask), [H, W])
                warning('    [skip] %s 的 mask 尺寸与图像不一致', matPath);
                continue;
            end

            Omega   = mask;          % 1=观测，0=缺失
            missing = ~Omega;        % 1=缺失（评估区）
            samp_rate = nnz(Omega) / numel(Omega);

            % --- 输出文件名 ---
            maskStem = regexprep(matName, '\.mat$','');
            saveName = sprintf('%s_IRNN_%s_%s.mat', sampleStem, shapeName, maskStem);
            savePath = fullfile(shapeOut, saveName);

            if exist(savePath, 'file')
                continue;
            end

            % =========================================================
            % IRNN：opRestriction + y=M(x,1)
            % =========================================================
            omega = find(Omega==1);              % 观测索引（线性）
            M = opRestriction(H*W, omega);

            x = Xfull01(:);
            y = M(x, 1);

            lambda_Init = max(abs(M(y,2))) * lambdaScale;

            tic;
            try
                % 若你的 IRNN.m 支持 tol 第9参：
                % Xrec01 = IRNN(fun, y, M, H, W, gamma, lambda_Init, lambda_rho, tol);
                % 若不支持第9参，则用 8 参版本：
                Xrec01 = IRNN(fun, y, M, H, W, gamma, lambda_Init, lambda_rho);

                timeSec = toc;

                Xrec01 = max(min(Xrec01,1),0);

                % 映射回 0..255 保存
                Xrecover = Xrec01 * s + xm;
                Xrecover = max(min(Xrecover,255),0);

                % --- 缺失区指标（你的 PSNR/SSIM 都是 missing=1） ---
                Psnr       = PSNR(Xfull0, Xrecover, missing);
                Ssim_local = SSIM_masked_gray(Xfull0, Xrecover, missing);

                fprintf('    - [%d/%d] %s | samp=%.3f | PSNR=%.2f | SSIM=%.4f | t=%.3fs\n', ...
                    ki, numel(mats), maskStem, samp_rate, Psnr, Ssim_local, timeSec);

                mask_shape = shapeName; %#ok<NASGU>
                mask_file  = matName;   %#ok<NASGU>

                if saveRecon
                    save(savePath, ...
                        'Xrec01','Xrecover','Psnr','Ssim_local', ...
                        'fun','gamma','lambda_Init','lambda_rho','lambdaScale','tol', ...
                        'Omega','missing','samp_rate', ...
                        'mask_shape','mask_file', ...
                        'imgName','matName', ...
                        'maxIter','eps_rec','xm','s','timeSec');
                else
                    save(savePath, ...
                        'Psnr','Ssim_local', ...
                        'fun','gamma','lambda_Init','lambda_rho','lambdaScale','tol', ...
                        'Omega','missing','samp_rate', ...
                        'mask_shape','mask_file', ...
                        'imgName','matName', ...
                        'maxIter','eps_rec','xm','s','timeSec');
                end

                if showFigures
                    Xmiss01 = Xfull01 .* Omega;
                    figure(1); clf;
                    subplot(1,3,1); imshow(Xfull01,[]); title('GT (norm)');
                    subplot(1,3,2); imshow(Omega);      title('mask (1=obs,0=miss)');
                    subplot(1,3,3); imshow(Xrec01,[]);  title(sprintf('IRNN rec | PSNR=%.2f', Psnr));
                    drawnow;
                end

            catch ME
                timeSec = toc;
                warning('    [FAIL] %s | %s | %s', sampleStem, maskStem, ME.message);
                Psnr = NaN; Ssim_local = NaN;

                save(savePath, ...
                    'Psnr','Ssim_local', ...
                    'fun','gamma','lambda_Init','lambda_rho','lambdaScale','tol', ...
                    'Omega','missing','samp_rate', ...
                    'imgName','matName', ...
                    'maxIter','eps_rec','xm','s','timeSec','ME');
            end
        end
    end
end

fprintf('\n✅ 全部处理完成。结果已保存到：\n%s\n', outRoot);
