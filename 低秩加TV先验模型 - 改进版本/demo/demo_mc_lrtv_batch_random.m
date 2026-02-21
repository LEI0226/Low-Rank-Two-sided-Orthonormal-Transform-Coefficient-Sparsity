%% demo_mc_lrtv_batch_hardproj.m
% =========================================================================
% 2D 矩阵补全（批量）：低秩(核范数) + TV(总变差) 联合先验（ADMM / Split Bregman）
%
% 已适配 HARD-PROJECTION 版 lrtv_mc_admm.m：
%   - 观测硬约束：P_Omega(X)=P_Omega(M)，内核每次 X-step 后投影
%   - 阈值：tau_nuc = lambda_nuc * sigma1(Mobs), tau_tv = lambda_tv * sigma1(Mobs)
%
% noiseLevel 规则（已修正）：
%   noiseLevel = 1  -> 缺失 10%
%   noiseLevel = 9  -> 缺失 90%
%
% 约定：
%   Omega：观测=1，缺失=0
%   指标：仅在缺失区域 missing=1 计算 PSNR/SSIM
% =========================================================================

clear; clc; close all;
addpath('../Core_files');

% -------------------- 路径设置（请按需修改） --------------------
imgDir  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\低秩加TV先验模型 - 改进版本\image_data';
outDir  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\低秩加TV先验模型 - 改进版本\output_hardproj';
if ~exist(outDir, 'dir'), mkdir(outDir); end

% -------------------- 超参数（你现在要调的是 lambda_nuc / lambda_tv） --------------------
lambda_nuc = 0.01;      % tau_nuc = lambda_nuc * sigma1(Mobs)
lambda_tv  = 0.0001;    % tau_tv  = lambda_tv  * sigma1(Mobs)

% -------------------- 求解器参数（与阈值无关，仍可保留“三件套”） --------------------
opts               = struct();
opts.mu1           = 1e-3;
opts.mu2           = 1e-3;
opts.maxit         = 300;
opts.tol           = 1e-5;
opts.cg_maxit      = 200;
opts.cg_tol        = 5e-5;
opts.verbose       = 1;
opts.tv_model      = 'iso';      % 'aniso' 或 'iso'

% ---- 三件套（默认开启即可）----
opts.mu_balance    = true;
opts.tau_incr      = 2;
opts.tau_decr      = 2;
opts.mu_max        = 1e6;
opts.mu_min        = 1e-6;
opts.eta_pr_du     = 10;

opts.over_relax    = 1.6;
opts.dual_damp     = 0.9;

% -------------------- 读取图像清单（仅灰度） --------------------
imgInfo  = dir(fullfile(imgDir, '*.tif'));
assert(~isempty(imgInfo), '⚠️ image_data 文件夹内未找到任何 .tif 图像');

pic_list = {imgInfo.name};
picNum   = numel(pic_list);

% -------------------- 固定随机种子：保证每张图的 10%~90% 掩码可复现 --------------------
rng(2017);

for picIndex = 1:picNum
    fprintf('picIndex = %d / %d\n', picIndex, picNum);

    pic_name = pic_list{picIndex};
    Xfull = double(imread(fullfile(imgDir, pic_name)));   % 0~255
    assert(ismatrix(Xfull), '图像 %s 不是灰度单通道，请先转灰度再运行。', pic_name);

    [H, W] = size(Xfull);

    % 预生成随机矩阵（与原 SVT 随机版一致）
    ind0 = randi(10, H, W) - 1;    % {0,1,...,9}

    % 为该样本创建输出目录
    sampleFolder = [pic_name(1:end-4), '_LRTV_HardProj'];
    sampleDir    = fullfile(outDir, sampleFolder);
    if ~exist(sampleDir, 'dir'), mkdir(sampleDir); end

    % -------------------- 逐 noiseLevel（缺失10%~90%） --------------------
    for noiseLevel = 1:9
        % =========================================================
        % 修正规则：
        %   noiseLevel=1 -> 缺失10%
        %   noiseLevel=9 -> 缺失90%
        %
        % 令 thr = 10 - noiseLevel，则观测率 = thr/10，缺失率 = noiseLevel/10
        % Omega = (ind0 < thr)  => 1=观测, 0=缺失
        % =========================================================
        thr   = 10 - noiseLevel;       % 9..1
        Omega = (ind0 < thr);          % 1=观测, 0=缺失
        Omega = logical(Omega);

        missing = ~Omega;             % 1=缺失, 0=观测
        Mobs    = Xfull .* Omega;     % 观测矩阵（缺失处=0）
        p_miss  = nnz(missing) / numel(missing);

        fprintf('\n==> [%d/%d] %s | noiseLevel=%d (%.0f%% missing)\n', ...
            picIndex, picNum, pic_name, noiseLevel, 100*p_miss);

        % ---------- 恢复（HARD-PROJECTION 内核） ----------
        [X_rec, out] = lrtv_mc_admm(Mobs, Omega, lambda_nuc, lambda_tv, opts);

        % ---------- 裁剪（可选） ----------
        X_rec = max(min(X_rec, 255), 0);

        % ---------- 评测（仅缺失区域） ----------
        Psnr_missing = PSNR(Xfull, X_rec, missing);
        Ssim_missing = SSIM_masked_gray(Xfull, X_rec, missing);

        fprintf('Masked-PSNR = %.2f dB | Masked-SSIM = %.4f | miss=%d px\n', ...
            Psnr_missing, Ssim_missing, nnz(missing));

        % ---------- 保存结果 ----------
        % 命名里显式写出缺失率（10~90），以及 lambda_nuc/lambda_tv
        missPct   = noiseLevel * 10;
        dataName  = sprintf('%s_miss%02d_lN%.4g_lT%.4g.mat', ...
                            pic_name(1:end-4), missPct, lambda_nuc, lambda_tv);
        savePath  = fullfile(sampleDir, dataName);

        Xrecover   = X_rec;
        Psnr       = Psnr_missing;
        Ssim_local = Ssim_missing;

        lambda = lambda_nuc;  % 保留你原字段习惯
        beta   = lambda_tv;
        r      = NaN;

        sigma1_Mobs = out.sigma1_Mobs;
        tau_nuc     = out.tau_nuc;
        tau_tv      = out.tau_tv;

        save(savePath, ...
            'Xrecover','Psnr','Ssim_local', ...
            'lambda','beta','r', ...
            'noiseLevel','missPct','pic_name', ...
            'lambda_nuc','lambda_tv','opts', ...
            'Omega','missing','p_miss', ...
            'sigma1_Mobs','tau_nuc','tau_tv','out');
    end
end

fprintf('\n✅ 全部处理完成。结果已保存到：\n%s\n', outDir);
