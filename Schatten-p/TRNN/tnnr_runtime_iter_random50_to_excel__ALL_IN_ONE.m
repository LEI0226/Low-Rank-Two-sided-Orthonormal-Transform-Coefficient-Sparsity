%% ===============================================================
% tnnr_runtime_iter_random50_to_excel__ALL_IN_ONE.m
%
% ✅ 一个文件搞定两件事（已合并）：
%   1) 内置【可返回真实迭代次数 it】的 TNNR_ADMM（作为本文件的 local function）
%   2) 统计【全部机织物样本】在【50%随机缺失】下：
%        - 总运行时间 timeSec（tic/toc）
%        - 实际迭代次数 it（真实 iter）
%        - 平均单迭代耗时 avgTimePerIterSec = timeSec/it
%      并导出 Excel：per_sample + stats
%
% ✅ 随机缺失方式与 HPO 脚本一致：
%   noiseLevel=5 -> missingPct=50% -> thr=10-noiseLevel=5 -> Omega = (ind0 < thr)
%   ind0 = randi(10,H,W)-1  in {0..9}, 每张图 rng(rngSeed+pi) 固定可复现
%
% 依赖（可选）：
%   - 若 doMetric=true 需要 Core_files/PSNR.m、Core_files/SSIM_masked_gray.m
%
% ===============================================================

clear; clc; close all;

%% ------------------ 1) 路径：工程根递归加入 + Core_files 优先 ------------------
thisFile = mfilename('fullpath');
[thisDir,~,~] = fileparts(thisFile);

addpath(genpath(thisDir));

coreDir = fullfile(thisDir, 'Core_files');
if exist(coreDir,'dir')
    addpath(coreDir, '-begin');
end
clear PSNR SSIM_masked_gray;
rehash;

%% ------------------ 2) 数据路径（按需修改） ------------------
imgRoot  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\Schatten-p\TRNN\image_data';
outBase  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\Schatten-p\TRNN\RUNTIME';
ensure_dir(outBase);

outXlsx  = fullfile(outBase, 'runtime_iter_random50_TNNR.xlsx');

%% ------------------ 3) 固定超参（论文最终那组） ------------------
beta   = 1;     % ← 改成你最终选定的 beta
rank_r = 1;     % 通常 r=1
maxIter = 1000;
tol     = 1e-4;

%% ------------------ 4) 50%随机缺失设置 ------------------
noiseLevel = 5;
missingPct = 50;
thr = 10 - noiseLevel;   % =5
rngSeed = 2017;

%% 是否额外算 PSNR/SSIM（仅缺失区），不需要就 false（推荐 false，省时间）
doMetric = false;

%% ------------------ 5) 扫描图像 ------------------
imgInfo = dir(fullfile(imgRoot, '*.tif'));
assert(~isempty(imgInfo), '图像目录下未找到任何 .tif：%s', imgRoot);
n = numel(imgInfo);

%% ------------------ 6) 逐样本统计字段 ------------------
Sample   = strings(n,1);
HList    = zeros(n,1);
WList    = zeros(n,1);

TimeSec  = nan(n,1);
IterV    = nan(n,1);
AvgIterTimeSec = nan(n,1);

PSNRv    = nan(n,1);
SSIMv    = nan(n,1);

Status   = strings(n,1);
Msg      = strings(n,1);

%% ------------------ 7) 主循环：逐样本跑一次（50%缺失） ------------------
fprintf('\n==================== TNNR Runtime @ 50%% Random Missing ====================\n');
fprintf('beta=%.6g, r=%d, maxIter=%d, tol=%.2e, rngSeed=%d\n\n', beta, rank_r, maxIter, tol, rngSeed);

for pi = 1:n
    imgName    = imgInfo(pi).name;
    sampleStem = imgName(1:end-4);
    Sample(pi) = string(sampleStem);

    % 读图（灰度）
    I = imread(fullfile(imgRoot, imgName));
    if ndims(I)==3, I = rgb2gray(I); end
    Xfull0 = double(I);               % 0..255
    [H,W] = size(Xfull0);
    HList(pi)=H; WList(pi)=W;

    % min-max 归一化到 [0,1]（与你 HPO 一致）
    xm = min(Xfull0(:));
    Xshift = Xfull0 - xm;
    s = max(Xshift(:));
    if s > 0
        Xfull01 = Xshift / s;
    else
        Xfull01 = zeros(size(Xfull0));
    end

    % 每张图固定 random 基底：rngSeed + pi（与你 HPO 一致）
    rng(rngSeed + pi);
    ind0  = randi(10, H, W) - 1;      % 0..9
    Omega = logical(ind0 < thr);      % 1=观测, 0=缺失
    missing = ~Omega;

    mask_image = Xfull01 .* Omega;

    try
        t0 = tic;
        [Xrec01, out] = TNNR_ADMM(mask_image, Omega, beta, rank_r, maxIter, tol);
        TimeSec(pi) = toc(t0);

        it = out.it;
        IterV(pi) = it;

        if ~isnan(it) && it > 0
            AvgIterTimeSec(pi) = TimeSec(pi) / it;
        end

        if doMetric
            Xrec01 = max(min(Xrec01,1),0);
            Xrecover = Xrec01 * s + xm;           % 回到 0..255
            Xrecover = max(min(Xrecover,255),0);

            PSNRv(pi) = PSNR(Xfull0, Xrecover, missing);
            SSIMv(pi) = SSIM_masked_gray(Xfull0, Xrecover, missing);

            fprintf('[%3d/%3d] %s | time=%.4fs | it=%d | perIter=%.6fs | PSNR=%.2f | SSIM=%.4f\n', ...
                pi,n,sampleStem,TimeSec(pi),it,AvgIterTimeSec(pi),PSNRv(pi),SSIMv(pi));
        else
            fprintf('[%3d/%3d] %s | miss=50%% | time=%.4fs | it=%d | perIter=%.6fs\n', ...
                pi,n,sampleStem,TimeSec(pi),it,AvgIterTimeSec(pi));
        end

        Status(pi)="OK";
        Msg(pi)="";

    catch ME
        Status(pi)="FAIL";
        Msg(pi)=string(ME.message);
        fprintf('[%3d/%3d] %s | FAIL: %s\n', pi,n,sampleStem, ME.message);
    end
end

%% ------------------ 8) per-sample 表 ------------------
T = table(Sample, HList, WList, repmat(missingPct,n,1), ...
          repmat(beta,n,1), repmat(rank_r,n,1), repmat(maxIter,n,1), repmat(tol,n,1), ...
          TimeSec, IterV, AvgIterTimeSec, PSNRv, SSIMv, Status, Msg, ...
          'VariableNames', {'sample','H','W','missingPct', ...
                            'beta','rank_r','maxIter','tol', ...
                            'timeSec','it','avgTimePerIterSec','psnr','ssim','status','msg'});

%% ------------------ 9) stats 表（整体统计） ------------------
validTime = TimeSec(~isnan(TimeSec));
validIt   = IterV(~isnan(IterV) & IterV>0);
validPer  = AvgIterTimeSec(~isnan(AvgIterTimeSec));

stats_name = [
    "N_total"
    "N_success"
    "N_fail"
    "mean_timeSec"
    "std_timeSec"
    "min_timeSec"
    "max_timeSec"
    "sum_timeSec"
    "mean_it"
    "std_it"
    "min_it"
    "max_it"
    "mean_avgTimePerIterSec"
    "std_avgTimePerIterSec"
    "min_avgTimePerIterSec"
    "max_avgTimePerIterSec"
    "beta"
    "rank_r"
    "maxIter"
    "tol"
    "rngSeed"
    "noiseLevel"
    "missingPct"
];

stats_value = [
    n
    sum(Status=="OK")
    sum(Status=="FAIL")
    mean(validTime)
    std(validTime)
    min(validTime)
    max(validTime)
    sum(validTime)
    mean(validIt)
    std(validIt)
    min(validIt)
    max(validIt)
    mean(validPer)
    std(validPer)
    min(validPer)
    max(validPer)
    beta
    rank_r
    maxIter
    tol
    rngSeed
    noiseLevel
    missingPct
];

if doMetric
    validPSNR = PSNRv(~isnan(PSNRv));
    validSSIM = SSIMv(~isnan(SSIMv));
    stats_name  = [stats_name; "mean_psnr"; "std_psnr"; "mean_ssim"; "std_ssim"];
    stats_value = [stats_value; mean(validPSNR); std(validPSNR); mean(validSSIM); std(validSSIM)];
end

S = table(stats_name, stats_value, 'VariableNames', {'stat','value'});

%% ------------------ 10) 写 Excel ------------------
writetable(T, outXlsx, 'Sheet', 'per_sample');
writetable(S, outXlsx, 'Sheet', 'stats');

fprintf('\n✅ 完成：50%%随机缺失下 TNNR_ADMM 时间+迭代次数统计\n');
if ~isempty(validTime) && ~isempty(validIt) && ~isempty(validPer)
    fprintf('   success=%d/%d | mean time=%.6fs | mean it=%.3f | mean perIter=%.6fs\n', ...
        sum(Status=="OK"), n, mean(validTime), mean(validIt), mean(validPer));
end
fprintf('   Excel：%s\n', outXlsx);

%% ============================ local functions ============================

function ensure_dir(p)
    if ~exist(p,'dir'), mkdir(p); end
end

function [TNNR_recon, out] = TNNR_ADMM(mask_image, mask, beta, r, maxIter, tol)
%
% TNNR-ADMM (Truncated Nuclear Norm Regularization) for Matrix Completion
% Ref:
%   Hu, Yao and Zhang, Debing and Ye, Jieping and Li, Xuelong and He, Xiaofei,
%   "Fast and accurate matrix completion via truncated nuclear norm regularization",
%   IEEE TPAMI, 2012.
%
% Inputs:
%   mask_image: observed image in [0,1]
%   mask      : 1=observed, 0=missing
%   beta      : penalty parameter
%   r         : truncated parameter
%   maxIter   : max iterations
%   tol       : stopping tolerance (relative change)
%
% Outputs:
%   TNNR_recon: recovered image in [0,1]
%   out       : struct with fields:
%               - it: actual iterations used
%               - toll: final relative change
%               - toll_hist: history (length it)
%

% Robust casting
mask = logical(mask~=0);
mask_image = double(mask_image);

% Initialization
X = mask_image;
Y = X;
W = X;
PICKS = find(mask==1);

toll_hist = nan(maxIter,1);

it = 0;
for iter = 1:maxIter
    it = iter;

    % (1) SVT step for X
    [U,S,V] = svd(W - Y/beta, 'econ');
    s = diag(S);
    s = max(s - 1/beta, 0);
    Xtemp = X;
    X = U * diag(s) * V';

    % (2) Update Al / Bl from W
    [U1,~,V1] = svd(W, 'econ');
    rr = min([r, size(U1,2), size(V1,2)]); % avoid r out of range
    Al = (U1(:,1:rr)).';
    Bl = (V1(:,1:rr)).';

    % (3) Update W with hard projection on observed entries
    W = X + (1/beta)*(Y + Al.'*Bl);
    W(PICKS) = mask_image(PICKS);

    % (4) Update Y
    Y = Y + beta*(X - W);

    % Stopping criterion (relative change)
    denom = norm(X,'fro');
    if denom < eps
        TOLL = norm(X - Xtemp,'fro');
    else
        TOLL = norm(X - Xtemp,'fro') / denom;
    end
    toll_hist(iter) = TOLL;

    if TOLL <= tol
        break;
    end
end

TNNR_recon = X;

out = struct();
out.it = it;
out.toll = toll_hist(it);
out.toll_hist = toll_hist(1:it);

end
