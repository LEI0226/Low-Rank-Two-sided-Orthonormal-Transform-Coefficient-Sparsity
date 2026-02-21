%% ===============================================================
% tnnSR_runtime_iter_random50_to_excel__ALL_IN_ONE.m
%
% ✅ 一个文件全打包：TNN-SR（TNN_SR_gray + TNN_admmAXB_L1 + IFL_L1_Norm_solver + dct_orthobasis）
% ✅ 在【50%随机缺失】下统计【全部机织物样本】：
%    - 总运行时间 timeSec（外层+内层完整 tic/toc）
%    - 总迭代次数 it_total = Σ iterations(每次调用TNN_admmAXB_L1的迭代数)
%    - 外层循环次数 out_iter_used
%    - 平均单迭代耗时 avgTimePerIterSec = timeSec / it_total
%    - 额外给出：mean(it_per_call) = it_total / out_iter_used
% 并导出 Excel：per_sample + stats 两个 sheet，论文可直接取均值/方差/总耗时。
%
% ✅ 随机缺失规则与你 HPO 完全一致：
%   noiseLevel=5 -> missing=50% -> thr=10-noiseLevel=5
%   Omega = (ind0 < thr), ind0 = randi(10,H,W)-1 in {0..9}
%   每张图固定 rng(rngSeed+pi) 以保证可复现且样本间掩码独立
%
% 你只需改两个路径：imgRoot / outBase
% 你只需改三个超参：r / beta / lambda
%
% ===============================================================

clear; clc; close all;

%% ------------------ 1) 路径：Core_files 优先（避免 PSNR shadow） ------------------
thisFile = mfilename('fullpath');
[thisDir,~,~] = fileparts(thisFile);

addpath(genpath(thisDir));                 % 本文件所在目录递归加入
coreDir = fullfile(thisDir, 'Core_files'); % 强制 Core_files 优先
if exist(coreDir,'dir')
    addpath(coreDir, '-begin');
end
clear PSNR SSIM_masked_gray;
rehash;

%% ------------------ 2) 数据路径（按需修改） ------------------
imgRoot  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\截断核范数显示基稀疏正则约束模型\image_data';
outBase  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\截断核范数显示基稀疏正则约束模型\RUNTIME';
ensure_dir(outBase);

outXlsx  = fullfile(outBase, 'runtime_iter_random50_TNNSR.xlsx');

%% ------------------ 3) 固定超参（论文最终那组） ------------------
r      = 15;
beta   = 0.001;
lambda = 0.1;

%% ------------------ 4) 50%随机缺失设置（严格一致） ------------------
noiseLevel = 5;
missingPct = 50;
thr = 10 - noiseLevel;   % =5
rngSeed = 2017;

%% 是否同时记录 PSNR/SSIM（缺失区）。如果你只要时间/迭代，设 false 更快更干净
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
IterTotal = nan(n,1);
OutIterUsed = nan(n,1);
AvgTimePerIterSec = nan(n,1);
MeanItPerCall = nan(n,1);

PSNRv    = nan(n,1);
SSIMv    = nan(n,1);

Status   = strings(n,1);
Msg      = strings(n,1);

fprintf('\n==================== TNN-SR Runtime @ 50%% Random Missing ====================\n');
fprintf('r=%d, lambda=%.6g, beta=%.6g, rngSeed=%d\n\n', r, lambda, beta, rngSeed);

%% ------------------ 7) 主循环：每张图跑一次（50%缺失） ------------------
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

    % 每张图固定 random 掩码：rngSeed+pi
    rng(rngSeed + pi);
    ind0  = randi(10, H, W) - 1;      % 0..9
    Omega = logical(ind0 < thr);      % 1=观测, 0=缺失
    missing = ~Omega;

    try
        t0 = tic;
        ret = TNN_SR_gray(Xfull, Omega, r, lambda, beta);   % ret.iter_total / ret.out_iter_used
        TimeSec(pi) = toc(t0);

        IterTotal(pi)   = ret.iter_total;
        OutIterUsed(pi) = ret.out_iter_used;

        if ~isnan(IterTotal(pi)) && IterTotal(pi) > 0
            AvgTimePerIterSec(pi) = TimeSec(pi) / IterTotal(pi);
        end
        if ~isnan(OutIterUsed(pi)) && OutIterUsed(pi) > 0
            MeanItPerCall(pi) = IterTotal(pi) / OutIterUsed(pi);
        end

        if doMetric
            PSNRv(pi) = ret.Psnr;
            if isfield(ret,'Ssim_local')
                SSIMv(pi) = ret.Ssim_local;
            else
                Xclip = max(min(ret.Xrecover,255),0);
                SSIMv(pi) = SSIM_masked_gray(Xfull, Xclip, missing);
            end

            fprintf('[%3d/%3d] %s | time=%.4fs | itTot=%d | out=%d | perIter=%.6fs | it/call=%.2f | PSNR=%.2f | SSIM=%.4f\n', ...
                pi,n,sampleStem,TimeSec(pi),IterTotal(pi),OutIterUsed(pi),AvgTimePerIterSec(pi),MeanItPerCall(pi),PSNRv(pi),SSIMv(pi));
        else
            fprintf('[%3d/%3d] %s | miss=50%% | time=%.4fs | itTot=%d | out=%d | perIter=%.6fs | it/call=%.2f\n', ...
                pi,n,sampleStem,TimeSec(pi),IterTotal(pi),OutIterUsed(pi),AvgTimePerIterSec(pi),MeanItPerCall(pi));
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
          repmat(lambda,n,1), repmat(beta,n,1), repmat(r,n,1), repmat(noiseLevel,n,1), repmat(rngSeed,n,1), ...
          TimeSec, IterTotal, OutIterUsed, MeanItPerCall, AvgTimePerIterSec, PSNRv, SSIMv, Status, Msg, ...
          'VariableNames', {'sample','H','W','missingPct', ...
                            'lambda','beta','r','noiseLevel','rngSeed', ...
                            'timeSec','it_total','out_iter_used','mean_it_per_call','avgTimePerIterSec','psnr','ssim','status','msg'});

%% ------------------ 9) stats 表（整体统计） ------------------
validTime = TimeSec(~isnan(TimeSec));
validIt   = IterTotal(~isnan(IterTotal) & IterTotal>0);
validOut  = OutIterUsed(~isnan(OutIterUsed) & OutIterUsed>0);
validPer  = AvgTimePerIterSec(~isnan(AvgTimePerIterSec));
validItCall = MeanItPerCall(~isnan(MeanItPerCall));

stats_name = [
    "N_total"
    "N_success"
    "N_fail"
    "mean_timeSec"
    "std_timeSec"
    "min_timeSec"
    "max_timeSec"
    "sum_timeSec"
    "mean_it_total"
    "std_it_total"
    "min_it_total"
    "max_it_total"
    "mean_out_iter_used"
    "std_out_iter_used"
    "min_out_iter_used"
    "max_out_iter_used"
    "mean_it_per_call"
    "std_it_per_call"
    "mean_avgTimePerIterSec"
    "std_avgTimePerIterSec"
    "lambda"
    "beta"
    "r"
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
    mean(validOut)
    std(validOut)
    min(validOut)
    max(validOut)
    mean(validItCall)
    std(validItCall)
    mean(validPer)
    std(validPer)
    lambda
    beta
    r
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

fprintf('\n✅ 完成：50%%随机缺失下 TNN-SR 时间+迭代统计\n');
if ~isempty(validTime) && ~isempty(validIt) && ~isempty(validPer)
    fprintf('   success=%d/%d | mean time=%.6fs | mean itTot=%.3f | mean perIter=%.6fs\n', ...
        sum(Status=="OK"), n, mean(validTime), mean(validIt), mean(validPer));
end
fprintf('   Excel：%s\n', outXlsx);

%% ============================ local functions ============================

function ensure_dir(p)
    if ~exist(p,'dir'), mkdir(p); end
end

function tag = val_to_tag(v)
% 把数值转成文件夹 tag（备用：你 HPO 用得到，这里统计脚本不依赖也保留）
    if isnan(v), tag='NaN'; return; end
    s = num2str(v,'%.6g');
    s = strrep(s,'.','p');
    s = strrep(s,'-','m');
    s = strrep(s,'e+','e');
    s = regexprep(s,'e\-([0-9]+)','em$1');
    tag = s;
end

%% ===============================================================
% TNN_SR_gray：外层迭代 + 每次调用 TNN_admmAXB_L1
% 这里做了两个关键增强：
%   1) 统计 out_iter_used
%   2) 累加每次 ADMM 的 iterations，得到 iter_total（真实总迭代数）
%% ===============================================================
function [ret] = TNN_SR_gray(matrix_pic, matrix_mask, R, lambda, beta)

Xfull = double(matrix_pic);
mask  = logical(matrix_mask ~= 0);
Xmiss = Xfull .* mask;

[m, n] = size(Xfull);
known  = mask;

% 外层循环最大次数（你原代码 number_of_out_iter=10）
number_of_out_iter = 10;

X = Xmiss;
M = X;                     % 观测数据（缺失处为0）
X_rec = zeros(m,n,number_of_out_iter);

iter_total   = 0;
out_iter_used = 0;

for out_iter = 1:number_of_out_iter
    out_iter_used = out_iter;

    [u, ~, v] = svd(X);
    A = u(:,1:R)'; 
    B = v(:,1:R)';

    % 每次 ADMM 的迭代数
    [X_tmp, it_k] = TNN_admmAXB_L1(A, B, X, M, known, beta, lambda);
    iter_total = iter_total + it_k;

    X_rec(:,:,out_iter) = X_tmp;

    if out_iter >= 2
        if norm(X_rec(:,:,out_iter) - X_rec(:,:,out_iter-1), 'fro') / max(norm(M,'fro'), eps) < 0.01
            X = X_rec(:,:,out_iter);
            break;
        end
    end

    X = X_rec(:,:,out_iter);
end

Xrecover = X;

% 裁剪到 [0,255]
tem_recover = max(min(Xrecover,255),0);

% 缺失区域掩码：1=缺失
missing = ones(size(mask)) - mask;

% PSNR/SSIM（缺失区）
Psnr = PSNR(Xfull, tem_recover, missing);
Ssim_local = SSIM_masked_gray(Xfull, tem_recover, missing);

ret.Psnr = Psnr;
ret.Xrecover = tem_recover;
ret.Ssim_local = Ssim_local;

% 关键：把迭代统计带回去
ret.iter_total   = iter_total;
ret.out_iter_used = out_iter_used;

end

%% ===============================================================
% TNN_admmAXB_L1：截断核范数 ADMM 优化器（等价替换版）
% 保留接口，但内部使用：
%   inv_rho = 0.01 * sigma1(Mobs)
%   rho_eff = 1 / inv_rho
% 同时返回 iterations=k
%% ===============================================================
function [X, iterations] = TNN_admmAXB_L1(A, B, X, M, known, rho, lambda)

MAX_ITER = 200;
[m,n] = size(M);

N = X;
Y = zeros(m,n);
Z = Y;
W = rand(m,n);

AB = A' * B;
eeppss = 0.0001;

B1 = dct_orthobasis(m);
B2 = dct_orthobasis(n);

% inv_rho = 0.01*sigma1(Mobs), rho_eff = 1/inv_rho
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
rho_eff = 1 / inv_rho;

for k = 1:MAX_ITER

    % ---------------- X-update ----------------
    tem = 0.5 * ( N - Y*inv_rho + B1*(W + Z*inv_rho)*B2' );

    lastX = X;
    [u, sigma, v] = svd(tem);

    X = u * max(sigma - inv_rho/2, 0) * v';

    if (norm(X-lastX,'fro')/max(norm(M,'fro'),eps) < eeppss)
        break;
    end

    % ---------------- W-update ----------------
    temp = B1' * X * B2 - Z*inv_rho;

    % W = argmin ||W||_1 + (mu/2)||W-temp||_F^2  with mu = rho_eff/lambda
    W = IFL_L1_Norm_solver(temp, rho_eff/lambda);

    % ---------------- N-update ----------------
    lastN = N;

    N = X + inv_rho*(Y + AB);

    % 观测投影
    N = M.*known + N.*(ones(size(N)) - known);

    if (norm(N-lastN,'fro')/max(norm(M,'fro'),eps) < eeppss)
        break;
    end

    % ---------------- dual update ----------------
    if (norm(X-N,'fro')/max(norm(M,'fro'),eps) < eeppss)
        break;
    end

    Y = Y + rho_eff*(X - N);
    Z = Z + rho_eff*(W - B1' * X * B2);

end

iterations = k;
end

%% ===============================================================
% IFL_L1_Norm_solver：软阈值
% solve: argmin_X ||X||_1 + (mu/2)||X-M||_F^2
%% ===============================================================
function X = IFL_L1_Norm_solver(M, mu)
X = sign(M) .* max(abs(M) - 1/mu, 0);
end

%% ===============================================================
% dct_orthobasis：正交 DCT 基
%% ===============================================================
function B = dct_orthobasis(N)
B = zeros(N);
alpha = [sqrt(1/N), repmat(sqrt(2/N),1,N-1)];
for k = 0:N-1
    for n = 0:N-1
        B(n+1,k+1) = alpha(k+1) * cos(pi*(2*n+1)*k/(2*N));
    end
end
end
