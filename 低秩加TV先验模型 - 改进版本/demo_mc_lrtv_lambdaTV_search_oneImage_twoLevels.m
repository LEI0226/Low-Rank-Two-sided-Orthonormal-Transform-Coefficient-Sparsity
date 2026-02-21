%% demo_mc_lrtv_lambdaTV_search_oneImage_twoLevels.m
% =========================================================================
% 仅使用【第一张】灰度图，做两档缺失率（noiseLevel=1 与 noiseLevel=9）补全；
% 对 lambda_tv 做网格搜索（lambda_nuc 固定）。
%
% 依赖：
%   • lrtv_mc_admm.m        —— 你的新内核（tau = lambda * sigma1(Mobs)）
%   • PSNR_masked.m         —— 仅缺失区 PSNR
%   • SSIM_masked_gray.m    —— 仅缺失区 SSIM
% =========================================================================

clear; clc; close all;

addpath('../Core_files');  % 确保包含 PSNR_masked.m / SSIM_masked_gray.m 等
% 如果 lrtv_mc_admm.m 不在当前路径，请 addpath 到其目录

%% -------------------- 路径设置（请按需修改） --------------------
imgDir  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\低秩加TV先验模型 - 改进版本\image_data';
outBase = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\低秩加TV先验模型 - 改进版本\output';

% 输出目录：单图两档 + lambda_tv 搜索
outDir  = fullfile(outBase, 'LRTV_lambdaTV_search_oneImage_twoLevels');
if ~exist(outDir,'dir'); mkdir(outDir); end

%% -------------------- 固定超参数：lambda_nuc（不搜索） --------------------
lambda_nuc = 0.01;

%% -------------------- 搜索超参数：lambda_tv --------------------
% 你可按需改成更密/更宽的范围
lambda_tv_list = [ ...
    1e-6 2e-6 5e-6 ...
    1e-5 2e-5 5e-5 ...
    1e-4 2e-4 5e-4 ...
    1e-3 2e-3 5e-3 ...
    1e-2 ];

%% -------------------- 求解器参数（与阈值无关） --------------------
opts               = struct();
opts.mu1           = 0.001;
opts.mu2           = 0.001;
opts.maxit         = 300;
opts.tol           = 1e-5;
opts.cg_maxit      = 200;
opts.cg_tol        = 5e-5;
opts.verbose       = 1;
opts.tv_model      = 'iso';

% 三件套
opts.mu_balance    = true;
opts.tau_incr      = 2;
opts.tau_decr      = 2;
opts.mu_max        = 1e6;
opts.mu_min        = 1e-6;
opts.eta_pr_du     = 10;

opts.over_relax    = 1.6;
opts.dual_damp     = 0.9;

% 固定阈值开关：建议 true（你现在的内核规则也是基于此）
opts.lock_tau      = true;

%% -------------------- 仅读取第一张图片 --------------------
imgInfo  = dir(fullfile(imgDir, '*.tif'));
assert(~isempty(imgInfo), '⚠️ image_data 文件夹内未找到任何 .tif 图像：%s', imgDir);

pic_name = imgInfo(1).name;
fprintf('Use ONLY the first image: %s\n', pic_name);

Xfull = double(imread(fullfile(imgDir, pic_name)));   % 0~255
assert(ndims(Xfull)==2, '图像 %s 不是灰度单通道，请先转灰度再运行。', pic_name);

[sizem, sizen] = size(Xfull);

%% -------------------- 固定随机掩码（可复现） --------------------
rng(2017);
ind0 = randi(10, sizem, sizen) - 1;  % ∈{0,...,9}

% 仅做 noiseLevel=1 与 9
noiseLevelList = [1, 9];

% 为该样本建子目录（更清晰）
sampleStem   = pic_name(1:end-4);
sampleOutDir = fullfile(outDir, sampleStem);
if ~exist(sampleOutDir,'dir'); mkdir(sampleOutDir); end

%% -------------------- 汇总表（保存为 .mat / .csv） --------------------
Mode      = {};
Sample    = {};
NoiseLv   = [];
PMiss     = [];
LambdaNuc = [];
LambdaTV  = [];
PSNRv     = [];
SSIMv     = [];
IterV     = [];
Sigma1v   = [];
TauNucV   = [];
TauTvV    = [];

%% -------------------- 主循环：两档缺失 × lambda_tv 网格 --------------------
for ni = 1:numel(noiseLevelList)
    noiseLevel = noiseLevelList(ni);

    % 你的原脚本定义：noiseLevel=1 -> ~90% missing，noiseLevel=9 -> ~10% missing
    missing = (ind0 >= noiseLevel);   % 1=缺失
    Omega   = 1 - missing;            % 观测=1 缺失=0
    Mobs    = Omega .* Xfull;
    p_miss  = nnz(missing) / numel(missing);

    % 输出子目录：按缺失档分开
    lvlOutDir = fullfile(sampleOutDir, sprintf('noiseLevel_%d', noiseLevel));
    if ~exist(lvlOutDir,'dir'); mkdir(lvlOutDir); end

    fprintf('\n==== noiseLevel=%d (%.0f%% missing) ====\n', noiseLevel, 100*p_miss);

    for ti = 1:numel(lambda_tv_list)
        lambda_tv = lambda_tv_list(ti);

        % 保存文件名：包含 lambda_nuc 与 lambda_tv，避免混淆
        % 用科学计数法 tag（把 1e-4 -> 1e-04 风格），并替换非法字符
        tag_tv  = sci_tag(lambda_tv);
        tag_nuc = sci_tag(lambda_nuc);

        saveName = sprintf('%s_LRTV_nl%d_lnuc_%s_ltv_%s.mat', ...
                           sampleStem, noiseLevel, tag_nuc, tag_tv);
        savePath = fullfile(lvlOutDir, saveName);

        if exist(savePath,'file')
            S = load(savePath);
            Psnr_missing = S.Psnr;
            Ssim_missing = S.Ssim_local;
            it           = S.it;
            sigma1_Mobs   = S.sigma1_Mobs;
            tau_nuc       = S.tau_nuc;
            tau_tv        = S.tau_tv;
        else
            fprintf('  [%d/%d] lambda_tv = %.3e\n', ti, numel(lambda_tv_list), lambda_tv);

            [X_rec, out] = lrtv_mc_admm(Mobs, Omega, lambda_nuc, lambda_tv, opts);

            % 评测（仅缺失区域）
            Psnr_missing = PSNR_masked(Xfull, X_rec, missing);
            Ssim_missing = SSIM_masked_gray(Xfull, X_rec, missing);

            % 保存（建议默认存重建，便于你做可视化对比；若怕磁盘大，可删 Xrecover）
            Xrecover   = X_rec;
            Psnr       = Psnr_missing;
            Ssim_local = Ssim_missing;

            lambda     = lambda_nuc;  %#ok<NASGU>
            beta       = lambda_tv;   %#ok<NASGU>
            r          = NaN;         %#ok<NASGU>

            sigma1_Mobs = out.sigma1_Mobs;
            tau_nuc     = out.tau_nuc;
            tau_tv      = out.tau_tv;
            it          = numel(out.hist.pr_res);

            save(savePath, ...
                'Xrecover','Psnr','Ssim_local', ...
                'lambda','beta','r', ...
                'lambda_nuc','lambda_tv','opts', ...
                'noiseLevel','pic_name', ...
                'p_miss','sigma1_Mobs','tau_nuc','tau_tv','out','it');
        end

        % 记录汇总
        Mode{end+1,1}      = 'lambda_tv_search';
        Sample{end+1,1}    = sampleStem;
        NoiseLv(end+1,1)   = noiseLevel;
        PMiss(end+1,1)     = p_miss;
        LambdaNuc(end+1,1) = lambda_nuc;
        LambdaTV(end+1,1)  = lambda_tv;
        PSNRv(end+1,1)     = Psnr_missing;
        SSIMv(end+1,1)     = Ssim_missing;
        IterV(end+1,1)     = it;
        Sigma1v(end+1,1)   = sigma1_Mobs;
        TauNucV(end+1,1)   = tau_nuc;
        TauTvV(end+1,1)    = tau_tv;
    end
end

%% -------------------- 汇总保存 --------------------
T = table(Mode, Sample, NoiseLv, PMiss, LambdaNuc, LambdaTV, PSNRv, SSIMv, IterV, Sigma1v, TauNucV, TauTvV, ...
          'VariableNames', {'mode','sample','noiseLevel','p_miss','lambda_nuc','lambda_tv','psnr','ssim','it','sigma1_Mobs','tau_nuc','tau_tv'});

save(fullfile(sampleOutDir, sprintf('%s_lambdaTV_search_summary.mat', sampleStem)), 'T', 'lambda_tv_list', 'lambda_nuc', 'noiseLevelList');
writetable(T, fullfile(sampleOutDir, sprintf('%s_lambdaTV_search_summary.csv', sampleStem)));

fprintf('\n✅ 完成：单图两档 + lambda_tv 搜索。\n输出目录：\n%s\n', sampleOutDir);

%% ============================ local functions ============================
function tag = sci_tag(x)
% 将数值转换成文件名友好的科学计数 tag：例如 1e-4 -> "1e-04"，0.01 -> "1e-02"
    if x == 0
        tag = '0';
        return;
    end
    s = sprintf('%.0e', x);          % e.g., '1e-04'
    s = strrep(s, '+', '');
    tag = s;
end
