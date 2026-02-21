%% ===============================================================
% nuclearSR_runtime_iter_random50_to_excel__ALL_IN_ONE.m
%
% ✅ 一个文件直接合并并完成统计（你上面 Nuclear_SR_gray + admmAXB_L1_nuclear + dct_orthobasis + 50%统计）
% 目标：统计【全部机织物样本】在【50%随机缺失】下：
%   - 总运行时间 timeSec（Nuclear_SR_gray 全流程 tic/toc）
%   - 真实迭代次数 it（来自 admmAXB_L1_nuclear 的 iterations）
%   - 平均单迭代耗时 avgTimePerIterSec = timeSec/it
% 并导出 Excel（per_sample + stats），方便写论文“实际运行复杂度分析”。
%
% ✅ 随机缺失规则与你 HPO 完全一致：
%   noiseLevel=5 -> missingPct=50% -> thr=10-noiseLevel=5
%   Omega = (ind0 < thr),  ind0 = randi(10,H,W)-1 in {0..9}
%   固定 rng(2017)（更严格：对每张图用 rngSeed+pi，保证可复现且跨样本独立）
%
% 说明：
%   - 这里按你当前 HPO 设置：beta=0.001，lambda=0.1（你也可改）
%   - 指标（PSNR/SSIM）默认不算（doMetric=false），只做时间/迭代统计更干净更快
%   - 若你想同时汇报 PSNR/SSIM（缺失区），把 doMetric=true
%
% ===============================================================

clear; clc; close all;

%% ------------------ 1) 路径：Core_files 优先（避免 PSNR shadow） ------------------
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
imgRoot  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\核范数显示基稀疏正则约束模型\image_data';
outBase  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\核范数显示基稀疏正则约束模型\RUNTIME';
ensure_dir(outBase);

outXlsx  = fullfile(outBase, 'runtime_iter_random50_NuclearSR.xlsx');

%% ------------------ 3) 固定超参（你论文最终那组） ------------------
beta   = 0.001;   % 你 HPO 固定
lambda = 0.1;     % 你当前写死 0.1；要跑网格就自己改成数组循环

%% ------------------ 4) 50%随机缺失设置（严格一致） ------------------
noiseLevel = 5;
missingPct = 50;
thr = 10 - noiseLevel;   % =5
rngSeed = 2017;

%% 是否额外算 PSNR/SSIM（缺失区），不需要就 false（推荐 false）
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

%% ------------------ 7) 主循环：每张图跑一次（50%缺失） ------------------
fprintf('\n==================== NuclearSR Runtime @ 50%% Random Missing ====================\n');
fprintf('lambda=%.6g, beta=%.6g, rngSeed=%d\n\n', lambda, beta, rngSeed);

for pi = 1:n
    imgName    = imgInfo(pi).name;
    sampleStem = imgName(1:end-4);
    Sample(pi) = string(sampleStem);

    % 读图（灰度）
    I = imread(fullfile(imgRoot, imgName));
    if ndims(I)==3, I = rgb2gray(I); end
    Xfull = double(I);               % 0..255
    [H,W] = size(Xfull);
    HList(pi)=H; WList(pi)=W;

    % 每张图固定 random 掩码：rngSeed+pi（更稳：避免样本之间掩码相关）
    rng(rngSeed + pi);
    ind0  = randi(10, H, W) - 1;      % 0..9
    Omega = logical(ind0 < thr);      % 1=观测, 0=缺失
    missing = ~Omega;

    try
        t0 = tic;
        ret = Nuclear_SR_gray(Xfull, Omega, lambda, beta);  % 内部会返回 iterations
        TimeSec(pi) = toc(t0);

        % iterations 来自 ret.iterations（我们在本文件的 Nuclear_SR_gray 里补了）
        it = ret.iterations;
        IterV(pi) = it;

        if ~isnan(it) && it > 0
            AvgIterTimeSec(pi) = TimeSec(pi) / it;
        end

        if doMetric
            % ret.Psnr 已经是缺失区 PSNR（按你 Nuclear_SR_gray 的实现）
            PSNRv(pi) = ret.Psnr;
            % SSIM 缺失区（更稳：再算一遍）
            tem_recover = max(min(ret.Xrecover,255),0);
            SSIMv(pi) = SSIM_masked_gray(Xfull, tem_recover, missing);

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
          repmat(lambda,n,1), repmat(beta,n,1), repmat(noiseLevel,n,1), repmat(rngSeed,n,1), ...
          TimeSec, IterV, AvgIterTimeSec, PSNRv, SSIMv, Status, Msg, ...
          'VariableNames', {'sample','H','W','missingPct', ...
                            'lambda','beta','noiseLevel','rngSeed', ...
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
    "lambda"
    "beta"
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
    lambda
    beta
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

fprintf('\n✅ 完成：50%%随机缺失下 Nuclear_SR_gray 时间+迭代次数统计\n');
if ~isempty(validTime) && ~isempty(validIt) && ~isempty(validPer)
    fprintf('   success=%d/%d | mean time=%.6fs | mean it=%.3f | mean perIter=%.6fs\n', ...
        sum(Status=="OK"), n, mean(validTime), mean(validIt), mean(validPer));
end
fprintf('   Excel：%s\n', outXlsx);

%% ============================ local functions ============================

function ensure_dir(p)
    if ~exist(p,'dir'), mkdir(p); end
end

%% -----------------------------------------------------------------------
% Nuclear_SR_gray：保留你的逻辑，并额外把 iterations 也打包返回
%% -----------------------------------------------------------------------
function [ret] = Nuclear_SR_gray(matrix_pic, matrix_mask, lambda, beta)

Xfull = double(matrix_pic);
mask  = logical(matrix_mask ~= 0);

X = Xfull .* mask;
known = mask;
M = X; % 观测数据（缺失处为0）

% 关键：拿到 iterations
[Xrecover, iterations] = admmAXB_L1_nuclear(X, M, known, beta, lambda);

% 裁剪到 [0,255]
tem_recover = max(Xrecover, 0);
tem_recover = min(tem_recover, 255);

% 缺失区 PSNR
Psnr = PSNR(Xfull, tem_recover, ones(size(mask)) - mask);

Xrecover = max(min(Xrecover,255),0);

ret.Psnr       = Psnr;
ret.Xrecover   = Xrecover;
ret.iterations = iterations;
end

%% -----------------------------------------------------------------------
% admmAXB_L1_nuclear（你给的 MINIMAL MOD 版本：保留接口 & 返回 iterations）
%% -----------------------------------------------------------------------
function [X, iterations] = admmAXB_L1_nuclear(X, M, known, rho, lambda)

MAX_ITER = 200;
[m,n] = size(M);

Z = zeros(m,n);
W = rand(m,n);

B1 = dct_orthobasis(m);
B2 = dct_orthobasis(n);

eeppss = 1e-4;

% MINIMAL MOD：inv_rho := 0.01*sigma1(Mobs)
try
    sigma1 = svds(double(M), 1);
catch
    s = svd(double(M), 'econ');
    sigma1 = s(1);
end
if sigma1 <= eps
    sigma1 = eps;
end
inv_rho = 0.01 * sigma1;

for k = 1:MAX_ITER
    lastX = X;

    % X-update (SVT)
    Tinv = B1 * (W + Z*inv_rho) * B2';
    [U, S, V] = svd(Tinv, 'econ');
    s = diag(S);
    s = max(s - inv_rho, 0);
    X = U * diag(s) * V';

    % Projection: 观测区一致
    X = X .* ~known + M .* known;

    % W-update (L1 soft-threshold in transform domain)
    TX   = B1' * X * B2;
    temp = TX - Z*inv_rho;

    % 注意：你原注释说“稀疏阈值仍用 lambda/rho（不改）”
    % 但你实现中实际用了 lambda*inv_rho（即 lambda*(1/rho)）
    % 这里严格按你当前代码执行：lambda*inv_rho
    W = sign(temp) .* max(abs(temp) - lambda*inv_rho, 0);

    % Dual update（保留原样）
    Z = Z + rho * (W - TX);

    % Stopping
    if k > 10 && norm(X - lastX, 'fro') / max(norm(M, 'fro'), eps) < eeppss
        break;
    end
end

iterations = k;
end

%% -----------------------------------------------------------------------
% dct_orthobasis（你提供版本）
%% -----------------------------------------------------------------------
function B = dct_orthobasis(N)
B = zeros(N);
alpha = [sqrt(1/N), repmat(sqrt(2/N),1,N-1)];
for k = 0:N-1
    for n = 0:N-1
        B(n+1,k+1) = alpha(k+1)*cos(pi*(2*n+1)*k/(2*N));
    end
end
end
