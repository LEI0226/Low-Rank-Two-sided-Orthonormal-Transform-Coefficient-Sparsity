%% ===============================================================
% irnn_runtime_iter_random50_to_excel__ALL_IN_ONE.m
%
% ✅ 一个文件：在【50%随机缺失】下，统计 IRNN 对【全部机织物样本】的：
%   - timeSec：每张图完整运行时间（tic/toc）
%   - it_total：总内循环迭代次数（while层每个lambda阶段的 ins 循环累计）
%   - stage_count：lambda 下降阶段数（while 循环次数）
%   - avgTimePerIterSec = timeSec / it_total
%   - meanIterPerStage  = it_total / stage_count
% 并导出 Excel：per_sample + stats 两个 sheet
%
% ✅ 随机缺失规则与你 HPO 保持一致：
%   noiseLevel=5 -> missing=50% -> thr=10-noiseLevel=5
%   Omega = (ind0 < thr), ind0 = randi(10,H,W)-1 in {0..9}
%   每张图固定 rng(rngSeed+pi) 保证可复现且样本间掩码独立
%
% ✅ 指标（可选 doMetric=true）：
%   缺失区 PSNR / SSIM（强制使用 Core_files 优先，避免 shadow）
%
% 你只需改：
%   imgRoot / outBase
%   fun / gamma / lambda_rho / lambdaScale / tol
%
% ===============================================================

clear; clc; close all;

%% ------------------ 1) 路径：工程根递归加入 + 强制 Core_files 优先 ------------------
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
imgRoot  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\IRNN（Iteratively Reweighted Nuclear Norm）\Iteratively-Reweighted-Nuclear-Norm-Minimization\image_data';
outBase  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\IRNN（Iteratively Reweighted Nuclear Norm）\Iteratively-Reweighted-Nuclear-Norm-Minimization\RUNTIME';
ensure_dir(outBase);

outXlsx  = fullfile(outBase, 'runtime_iter_random50_IRNN.xlsx');

%% ------------------ 3) 固定 IRNN 超参（论文最终那组） ------------------
fun         = 'lp';     % lp / scad / logarithm / mcp / etp
gamma       = 0.35;     % lp 的 p
lambda_rho  = 0.5;      % λ 衰减
lambdaScale = 700;      % lambda_Init = max(abs(M(y,2))) * lambdaScale
tol         = 1e-5;     % IRNN 内部停止阈值（相对）

% 检查 nonconvex fun 是否存在（如 lp_sg.m）
sgName = [fun '_sg'];
assert(exist(sgName,'file')==2, '❌ 未找到 %s.m，请确认 nonconvex_funs 已加入路径。', sgName);

%% ------------------ 4) 50%随机缺失设置（严格一致） ------------------
noiseLevel = 5;
missingPct = 50;
thr = 10 - noiseLevel;        % 5
rngSeed = 2017;

%% 是否统计 PSNR/SSIM（缺失区）。只要时间/迭代就设 false
doMetric = false;

%% ------------------ 5) 扫描图像 ------------------
imgInfo = dir(fullfile(imgRoot, '*.tif'));
assert(~isempty(imgInfo), '图像目录下未找到任何 .tif：%s', imgRoot);
n = numel(imgInfo);

%% ------------------ 6) per-sample 字段 ------------------
Sample   = strings(n,1);
HList    = zeros(n,1);
WList    = zeros(n,1);

TimeSec  = nan(n,1);
IterTotal = nan(n,1);          % 总内循环次数（真实）
StageCount = nan(n,1);         % lambda 下降阶段数（while 次数）
MeanIterPerStage = nan(n,1);
AvgTimePerIterSec = nan(n,1);

PSNRv    = nan(n,1);
SSIMv    = nan(n,1);

Status   = strings(n,1);
Msg      = strings(n,1);

fprintf('\n==================== IRNN Runtime @ 50%% Random Missing ====================\n');
fprintf('fun=%s, gamma=%g, lambda_rho=%g, lambdaScale=%g, tol=%g, rngSeed=%d\n\n', ...
    fun, gamma, lambda_rho, lambdaScale, tol, rngSeed);

%% ------------------ 7) 主循环：每张图跑一次（50%缺失） ------------------
for pi = 1:n
    imgName    = imgInfo(pi).name;
    sampleStem = imgName(1:end-4);
    Sample(pi) = string(sampleStem);

    % 读图（灰度）
    I = imread(fullfile(imgRoot, imgName));
    if ndims(I)==3, I = rgb2gray(I); end
    Xfull0 = double(I);                  % 0..255
    [H,W] = size(Xfull0);
    HList(pi)=H; WList(pi)=W;

    % 归一化到 [0,1]（与 HPO 一致）
    xm = min(Xfull0(:));
    Xshift = Xfull0 - xm;
    s = max(Xshift(:));
    if s > 0
        Xfull01 = Xshift / s;
    else
        Xfull01 = zeros(size(Xfull0));
    end

    % 固定随机掩码：rngSeed+pi
    rng(rngSeed + pi);
    ind0  = randi(10, H, W) - 1;         % 0..9
    Omega = logical(ind0 < thr);         % 1=观测, 0=缺失
    missing = ~Omega;

    try
        % 构造 restriction operator
        omega = find(Omega==1);
        M = opRestriction(H*W, omega);

        x = Xfull01(:);
        y = M(x, 1);

        lambda_Init = max(abs(M(y,2))) * lambdaScale;

        % 运行 IRNN（带迭代统计）
        t0 = tic;
        [Xrec01, info] = IRNN_with_stats(fun, y, M, H, W, gamma, lambda_Init, lambda_rho, tol);
        TimeSec(pi) = toc(t0);

        IterTotal(pi)  = info.it_total;
        StageCount(pi) = info.stage_count;

        if ~isnan(IterTotal(pi)) && IterTotal(pi) > 0
            AvgTimePerIterSec(pi) = TimeSec(pi) / IterTotal(pi);
        end
        if ~isnan(StageCount(pi)) && StageCount(pi) > 0
            MeanIterPerStage(pi) = IterTotal(pi) / StageCount(pi);
        end

        if doMetric
            Xrec01 = max(min(Xrec01,1),0);
            Xrecover = Xrec01 * s + xm;
            Xrecover = max(min(Xrecover,255),0);

            PSNRv(pi) = PSNR(Xfull0, Xrecover, missing);
            SSIMv(pi) = SSIM_masked_gray(Xfull0, Xrecover, missing);

            fprintf('[%3d/%3d] %s | time=%.4fs | itTot=%d | stage=%d | perIter=%.6fs | it/stage=%.2f | PSNR=%.2f | SSIM=%.4f\n', ...
                pi,n,sampleStem,TimeSec(pi),IterTotal(pi),StageCount(pi),AvgTimePerIterSec(pi),MeanIterPerStage(pi),PSNRv(pi),SSIMv(pi));
        else
            fprintf('[%3d/%3d] %s | miss=50%% | time=%.4fs | itTot=%d | stage=%d | perIter=%.6fs | it/stage=%.2f\n', ...
                pi,n,sampleStem,TimeSec(pi),IterTotal(pi),StageCount(pi),AvgTimePerIterSec(pi),MeanIterPerStage(pi));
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
          repmat(string(fun),n,1), repmat(gamma,n,1), repmat(lambda_rho,n,1), repmat(lambdaScale,n,1), repmat(tol,n,1), ...
          repmat(noiseLevel,n,1), repmat(rngSeed,n,1), ...
          TimeSec, IterTotal, StageCount, MeanIterPerStage, AvgTimePerIterSec, PSNRv, SSIMv, Status, Msg, ...
          'VariableNames', {'sample','H','W','missingPct', ...
                            'fun','gamma','lambda_rho','lambdaScale','tol', ...
                            'noiseLevel','rngSeed', ...
                            'timeSec','it_total','stage_count','meanIterPerStage','avgTimePerIterSec','psnr','ssim','status','msg'});

%% ------------------ 9) stats 表 ------------------
validTime = TimeSec(~isnan(TimeSec));
validIt   = IterTotal(~isnan(IterTotal) & IterTotal>0);
validStg  = StageCount(~isnan(StageCount) & StageCount>0);
validPer  = AvgTimePerIterSec(~isnan(AvgTimePerIterSec));
validItStg= MeanIterPerStage(~isnan(MeanIterPerStage));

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
    "mean_stage_count"
    "std_stage_count"
    "min_stage_count"
    "max_stage_count"
    "mean_it_per_stage"
    "std_it_per_stage"
    "mean_avgTimePerIterSec"
    "std_avgTimePerIterSec"
    "fun"
    "gamma"
    "lambda_rho"
    "lambdaScale"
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
    mean(validStg)
    std(validStg)
    min(validStg)
    max(validStg)
    mean(validItStg)
    std(validItStg)
    mean(validPer)
    std(validPer)
    string(fun)
    gamma
    lambda_rho
    lambdaScale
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

fprintf('\n✅ 完成：50%%随机缺失下 IRNN 时间+迭代统计\n');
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
    if isnan(v), tag='NaN'; return; end
    s = num2str(v,'%.6g');
    s = strrep(s,'.','p');
    s = strrep(s,'-','m');
    s = strrep(s,'e+','e');
    s = regexprep(s,'e\-([0-9]+)','em$1');
    tag = s;
end

%% ===============================================================
% IRNN_with_stats：在原 IRNN 基础上“只加统计，不改算法”
% - it_total：累计 ins 循环次数（每一次 f_current 更新都算 1 iter）
% - stage_count：lambda 下降次数（while lambda > lambda_Target 的轮数）
%% ===============================================================
function [X, info] = IRNN_with_stats(fun,y,M,m,n,gamma,lambda_Init,lambda_rho,tol)

if nargin < 6, gamma = 1; end
if nargin < 7, lambda_Init = max(abs(M(y,2))); end
if nargin < 8, lambda_rho = 0.9; end
if nargin < 9, tol = 1e-5; end

hfun_sg = str2func([fun '_sg']);

lambda = lambda_Init;
lambda_Target = lambda_Init * 1e-5;
mu = 1.1;
insweep = 200;

x = zeros(m*n,1);
f_current = norm(y-M(x,1)) + lambda*norm(x,1);

it_total = 0;
stage_count = 0;

while lambda > lambda_Target
    stage_count = stage_count + 1;

    for ins = 1:insweep
        f_previous = f_current;

        x = x + (1/mu)*M(y - M(x,1),2);

        [U,S,V] = svd(reshape(x,[m,n]),'econ');
        sigma = diag(S);

        w = hfun_sg(sigma,gamma,lambda);

        sigma = sigma - w/mu;
        svp = length(find(sigma>0));
        sigma = sigma(1:svp);

        X = U(:,1:svp)*diag(sigma)*V(:,1:svp)';
        x = X(:);

        f_current = norm(y-M(x,1)) + lambda*norm(x,1);

        it_total = it_total + 1;

        if norm(f_current-f_previous)/norm(f_current + f_previous) < tol
            break;
        end
    end

    if norm(y-M(x,1)) < tol
        break;
    end

    lambda = lambda_rho * lambda;
end

info = struct();
info.it_total = it_total;
info.stage_count = stage_count;
info.lambda_Init = lambda_Init;
info.lambda_Target = lambda_Target;
info.mu = mu;
info.insweep = insweep;
info.tol = tol;

end

%% ===============================================================
% opRestriction：你原始版本（保持一致）
%% ===============================================================
function op = opRestriction(n,idx)
if (min(idx) < 1) || (max(idx) > n)
   error('Index parameter must be integer and match dimensions of the operator');
end
op = @(x,mode) opRestriction_intrnl(n,idx,x,mode);

function y = opRestriction_intrnl(n,idx,x,mode)
m = length(idx);
checkDimensions(m,n,x,mode);
if mode == 0
   y = {m,n,[0,1,0,1],{'Restriction'}};
elseif mode == 1
   y = x(idx);
else
   y = zeros(n,1);
   y(idx) = x;
end
end
end

%% ===============================================================
% checkDimensions：Sparco 依赖的小工具（否则 opRestriction 可能报错）
% （很多工程里这个函数在别处，这里补齐以保证“单文件可跑”）
%% ===============================================================
function checkDimensions(m,n,x,mode)
if mode == 1
    if numel(x) ~= n
        error('Dimension mismatch: mode=1 expects length %d vector.', n);
    end
elseif mode == 2
    if numel(x) ~= m
        error('Dimension mismatch: mode=2 expects length %d vector.', m);
    end
end
end
