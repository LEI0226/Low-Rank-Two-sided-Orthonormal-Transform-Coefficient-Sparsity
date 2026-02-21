%% ===============================================================
% svt_runtime_iter_random50_to_excel.m
%
% 目的：
%   统计【全部机织物样本】在【50%随机缺失】下的：
%     - 实际迭代次数 it（SVT_MC 返回）
%     - 运行时间 timeSec（tic/toc）
%     - SVD 总次数 svdCalls = 1 + it（因代码：先 svd(M) 一次 + 每次迭代 svd(Z)）
%   计算整体平均/方差/最小/最大，并导出 Excel 便于论文取用。
%
% 随机缺失方式：与 hpo_SVT_MC.m 一致（ind0~{0..9}；Omega=(ind0<thr)）
% 50%缺失：noiseLevel=5 -> thr=5 -> Omega=(ind0<5)
% ===============================================================

clear; clc; close all;

%% ------------------ 路径：按需修改 ------------------
addpath('Core_files');  % 若不需要指标，也可以不加

imgRoot  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\核范数矩阵本身稀疏正则约束模型\image_data';
outBase  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\核范数矩阵本身稀疏正则约束模型\RUNTIME';
if ~exist(outBase,'dir'), mkdir(outBase); end
outXlsx  = fullfile(outBase, 'runtime_iter_random50_SVT.xlsx');

%% ------------------ SVT 参数（与你 SVT_MC 一致） ------------------
mu      = 0.01;     % ← 改成你最终用于论文的 mu
maxIter = 300;
epsStop = 1e-4;

%% ------------------ 50%随机缺失 ------------------
noiseLevel = 5;
missingPct = 50;
thr        = 10 - noiseLevel; % =5

%% 是否额外计算 PSNR/SSIM（仅缺失区），不需要可关
doMetric = false;

%% ------------------ 扫描图像 ------------------
imgInfo = dir(fullfile(imgRoot, '*.tif'));
assert(~isempty(imgInfo), '图像目录下未找到任何 .tif：%s', imgRoot);

rng(2017); % 固定随机性，保证可复现

n = numel(imgInfo);

Sample   = strings(n,1);
HList    = zeros(n,1);
WList    = zeros(n,1);
Missing  = repmat(missingPct, n, 1);

TimeSec  = zeros(n,1);
IterV    = zeros(n,1);
SvdCalls = zeros(n,1);

PSNRv    = nan(n,1);
SSIMv    = nan(n,1);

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

    M = Xfull .* Omega;

    % 计时：包含 SVT_MC 内部全部耗时（含 SVD）
    t0 = tic;
    [Xrecover, it] = SVT_MC(M, Omega, mu, maxIter, epsStop);
    TimeSec(i) = toc(t0);

    IterV(i) = it;

    % 你的 SVT_MC 核心：svd(M) 1 次 + 每迭代 svd(Z) 1 次
    SvdCalls(i) = 1 + it;

    if doMetric
        Xrecover = max(min(Xrecover,255),0);
        PSNRv(i) = PSNR(Xfull, Xrecover, ~Omega);
        SSIMv(i) = SSIM_masked_gray(Xfull, Xrecover, ~Omega);
        fprintf('[%3d/%3d] %s | time=%.4fs | it=%d | svd=%d | PSNR=%.2f | SSIM=%.4f\n', ...
            i,n,sampleStem,TimeSec(i),it,SvdCalls(i),PSNRv(i),SSIMv(i));
    else
        fprintf('[%3d/%3d] %s | miss=50%% | time=%.4fs | it=%d | svdCalls=%d\n', ...
            i,n,sampleStem,TimeSec(i),it,SvdCalls(i));
    end
end

%% ------------------ per-sample 表 ------------------
T = table(Sample, HList, WList, Missing, ...
          repmat(mu,n,1), repmat(maxIter,n,1), repmat(epsStop,n,1), ...
          TimeSec, IterV, SvdCalls, PSNRv, SSIMv, ...
          'VariableNames', {'sample','H','W','missingPct','mu','Kmax','eps', ...
                            'timeSec','it','svdCalls','psnr','ssim'});

%% ------------------ stats 表（整体统计） ------------------
stats_name = [
    "N"
    "mean_timeSec"
    "std_timeSec"
    "min_timeSec"
    "max_timeSec"
    "sum_timeSec"
    "mean_it"
    "std_it"
    "min_it"
    "max_it"
    "mean_svdCalls"
    "std_svdCalls"
    "min_svdCalls"
    "max_svdCalls"
];

stats_value = [
    n
    mean(TimeSec)
    std(TimeSec)
    min(TimeSec)
    max(TimeSec)
    sum(TimeSec)
    mean(IterV)
    std(IterV)
    min(IterV)
    max(IterV)
    mean(SvdCalls)
    std(SvdCalls)
    min(SvdCalls)
    max(SvdCalls)
];

if doMetric
    stats_name  = [stats_name; "mean_psnr"; "std_psnr"; "mean_ssim"; "std_ssim"];
    stats_value = [stats_value; mean(PSNRv,'omitnan'); std(PSNRv,'omitnan'); ...
                               mean(SSIMv,'omitnan'); std(SSIMv,'omitnan')];
end

S = table(stats_name, stats_value, 'VariableNames', {'stat','value'});

%% ------------------ 写 Excel（两个 sheet） ------------------
writetable(T, outXlsx, 'Sheet', 'per_sample');
writetable(S, outXlsx, 'Sheet', 'stats');

fprintf('\n✅ 完成：50%%随机缺失下 SVT_MC 时间 + 迭代次数统计\n');
fprintf('   N=%d | mean time=%.6fs | mean it=%.3f | mean svdCalls=%.3f\n', ...
    n, mean(TimeSec), mean(IterV), mean(SvdCalls));
fprintf('   Excel：%s\n', outXlsx);
