%% ===============================================================
% lrtv_runtime_iter_random50_to_excel.m
%
% 目的：
%   统计【全部机织物样本】在【50%随机缺失】下 LRTV Hard-Projection 的：
%     - 实际运行时间 timeSec（tic/toc）
%     - ADMM 外层迭代次数 it（numel(out.hist.obj)）
%     - 每次迭代平均耗时 avgTimePerIterSec = timeSec/it
%   并导出 Excel（per_sample + stats 两个 sheet），用于论文复杂度分析。
%
% 随机缺失方式：与 hpo_LRTV_HardProj_lambdaTV.m 一致
% 50%缺失：noiseLevel=5 -> thr=5 -> Omega=(ind0<5)
% ===============================================================

clear; clc; close all;

%% ------------------ 路径：按需修改 ------------------
addpath('Core_files');   % PSNR.m / SSIM_masked_gray.m（如不算指标也可不加）
% addpath('...lrtv_mc_admm.m所在目录...'); % 若求解器不在当前路径，请自行 addpath

imgRoot  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\低秩加TV先验模型 - 改进版本\image_data';
outBase  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\低秩加TV先验模型 - 改进版本\RUNTIME';
if ~exist(outBase,'dir'), mkdir(outBase); end
outXlsx  = fullfile(outBase, 'runtime_iter_random50_LRTV.xlsx');

%% ------------------ LRTV 参数（按你最终用于论文的设置填写） ------------------
lambda_nuc = 0.01;        % 你的脚本固定值
lambda_tv  = 6e-6;        % ← 改成你最终选定的 best（你表里是 6e-6）

opts               = struct();
opts.mu1           = 1e-3;
opts.mu2           = 1e-3;
opts.maxit         = 300;
opts.tol           = 1e-5;
opts.cg_maxit      = 200;
opts.cg_tol        = 5e-5;
opts.verbose       = 0;
opts.tv_model      = 'iso';
opts.over_relax    = 1.6;
opts.dual_damp     = 0.9;

%% ------------------ 50%随机缺失 ------------------
noiseLevel = 5;
missingPct = 50;
thr        = 10 - noiseLevel; % =5

%% 是否额外计算 PSNR/SSIM（仅缺失区），不需要可关
doMetric = false;

%% ------------------ 扫描图像 ------------------
imgInfo = dir(fullfile(imgRoot, '*.tif'));
assert(~isempty(imgInfo), '图像目录下未找到任何 .tif：%s', imgRoot);

rng(2017); % 固定随机性：保证可复现

n = numel(imgInfo);

Sample   = strings(n,1);
HList    = zeros(n,1);
WList    = zeros(n,1);
Missing  = repmat(missingPct, n, 1);

TimeSec  = nan(n,1);
IterV    = nan(n,1);
AvgIterTimeSec = nan(n,1);

PSNRv    = nan(n,1);
SSIMv    = nan(n,1);

Status   = strings(n,1);
Msg      = strings(n,1);

%% ------------------ 逐样本运行并统计 ------------------
for i = 1:n
    imgName    = imgInfo(i).name;
    sampleStem = imgName(1:end-4);
    Sample(i)  = string(sampleStem);

    I = imread(fullfile(imgRoot, imgName));
    if ndims(I)==3, I = rgb2gray(I); end
    Xfull = double(I);
    [H,W] = size(Xfull);
    HList(i)=H; WList(i)=W;

    % 生成与 HPO 一致的 ind0（0..9）
    ind0 = uint8(randi(10, H, W) - 1);

    % 50%缺失：Omega=1观测，0缺失
    Omega = (ind0 < thr);
    Omega = logical(Omega);

    Mobs = Xfull .* Omega;

    try
        t0 = tic;
        [Xrecover, out] = lrtv_mc_admm(Mobs, Omega, lambda_nuc, lambda_tv, opts);
        TimeSec(i) = toc(t0);

        % 迭代次数口径：与你 HPO 一致
        if isfield(out,'hist') && isfield(out.hist,'obj')
            it = numel(out.hist.obj);
        else
            it = NaN;
        end
        IterV(i) = it;

        if ~isnan(it) && it > 0
            AvgIterTimeSec(i) = TimeSec(i) / it;
        end

        if doMetric
            Xrecover = max(min(Xrecover,255),0);
            PSNRv(i) = PSNR(Xfull, Xrecover, ~Omega);
            SSIMv(i) = SSIM_masked_gray(Xfull, Xrecover, ~Omega);
            fprintf('[%3d/%3d] %s | time=%.4fs | it=%d | perIter=%.6fs | PSNR=%.2f | SSIM=%.4f\n', ...
                i,n,sampleStem,TimeSec(i),it,AvgIterTimeSec(i),PSNRv(i),SSIMv(i));
        else
            fprintf('[%3d/%3d] %s | miss=50%% | time=%.4fs | it=%d | perIter=%.6fs\n', ...
                i,n,sampleStem,TimeSec(i),it,AvgIterTimeSec(i));
        end

        Status(i) = "OK";
        Msg(i)    = "";

    catch ME
        Status(i) = "FAIL";
        Msg(i)    = string(ME.message);
        fprintf('[%3d/%3d] %s | FAIL: %s\n', i,n,sampleStem, ME.message);
    end
end

%% ------------------ per-sample 表 ------------------
T = table(Sample, HList, WList, Missing, ...
          repmat(lambda_nuc,n,1), repmat(lambda_tv,n,1), ...
          TimeSec, IterV, AvgIterTimeSec, PSNRv, SSIMv, Status, Msg, ...
          'VariableNames', {'sample','H','W','missingPct', ...
                            'lambda_nuc','lambda_tv', ...
                            'timeSec','it','avgTimePerIterSec','psnr','ssim','status','msg'});

%% ------------------ stats 表（整体统计，自动忽略失败/NaN） ------------------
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
];

if doMetric
    validPSNR = PSNRv(~isnan(PSNRv));
    validSSIM = SSIMv(~isnan(SSIMv));
    stats_name  = [stats_name; "mean_psnr"; "std_psnr"; "mean_ssim"; "std_ssim"];
    stats_value = [stats_value; mean(validPSNR); std(validPSNR); mean(validSSIM); std(validSSIM)];
end

S = table(stats_name, stats_value, 'VariableNames', {'stat','value'});

%% ------------------ 写 Excel（两个 sheet） ------------------
writetable(T, outXlsx, 'Sheet', 'per_sample');
writetable(S, outXlsx, 'Sheet', 'stats');

fprintf('\n✅ 完成：50%%随机缺失下 LRTV(lrtv_mc_admm) 时间 + 迭代次数统计\n');
fprintf('   success=%d/%d | mean time=%.6fs | mean it=%.3f | mean perIter=%.6fs\n', ...
    sum(Status=="OK"), n, mean(validTime), mean(validIt), mean(validPer));
fprintf('   Excel：%s\n', outXlsx);
