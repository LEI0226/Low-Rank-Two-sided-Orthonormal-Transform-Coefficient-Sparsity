%% split_csv_to_excel_by_lambda_with_stats_TNNSR.m
% 需求（适配 hpo_TNNSR_lambda.m 输出）：
% 1) summary_random.csv 与 summary_mask.csv 分开保存为两个 Excel 文件（每个 lambda 一个 sheet）
% 2) random：每个 sheet（固定 lambda）在末尾追加三类均值统计：
%       - 按 sample 分组：mean(psnr), mean(ssim), mean(elapsed), n
%       - 按 missingPct 分组：mean(psnr), mean(ssim), mean(elapsed), n
%       - 全部样本总体均值：mean(psnr), mean(ssim), mean(elapsed), n
% 3) mask：每个 sheet（固定 lambda）在末尾追加四类均值统计：
%       - 按 sample 分组
%       - 按 shape 分组
%       - 按 (shape, maskid) 联合分组
%       - 全部样本总体均值
%
% 说明：
% - 适配你的 HPO 输出列：
%   random: mode,lambda,sample,missingPct,psnr,ssim,elapsed
%   mask:   mode,lambda,sample,shape,maskid,psnr,ssim,elapsed
% - 依赖：MATLAB 支持 writecell（R2019a+ 通常可用）

clear; clc;

%% ---------------- 路径（按需修改：与 hpo_TNNSR_lambda.m 的 outBase 一致） ----------------
outBase = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\截断核范数显示基稀疏正则约束模型\HPO_lambda_TNNSR';

csv_random = fullfile(outBase, 'random', 'summary_random.csv');
csv_mask   = fullfile(outBase, 'mask',   'summary_mask.csv');

xlsx_random = fullfile(outBase, 'random', 'summary_random_by_lambda.xlsx');
xlsx_mask   = fullfile(outBase, 'mask',   'summary_mask_by_lambda.xlsx');

assert(exist(csv_random,'file')==2, '找不到文件：%s', csv_random);
assert(exist(csv_mask,'file')==2,   '找不到文件：%s', csv_mask);

%% ---------------- 读取 CSV ----------------
T_random = readtable(csv_random);
T_mask   = readtable(csv_mask);

%% ---------------- random -> Excel（按 lambda 分 sheet + 追加统计） ----------------
if exist(xlsx_random,'file')==2, delete(xlsx_random); end
write_random_excel_by_lambda_with_elapsed(T_random, xlsx_random);

%% ---------------- mask -> Excel（按 lambda 分 sheet + 追加统计） ----------------
if exist(xlsx_mask,'file')==2, delete(xlsx_mask); end
write_mask_excel_by_lambda_with_elapsed(T_mask, xlsx_mask);

fprintf('✅ 完成。\n  random: %s\n  mask:   %s\n', xlsx_random, xlsx_mask);

%% ============================ local functions ============================

function write_random_excel_by_lambda_with_elapsed(T, outXlsx)
    mustHaveCols(T, {'mode','lambda','sample','missingPct','psnr','ssim','elapsed'});

    lamVals = unique(T.lambda);
    lamVals = sort(lamVals);

    for i = 1:numel(lamVals)
        lam = lamVals(i);
        Ti  = T(abs(T.lambda - lam) < 1e-18, :);

        sheetName = ['lam_' val_to_tag(lam)];
        sheetName = safe_sheet_name(sheetName);

        % 主表列数（用于对齐写入）
        mainCols = Ti.Properties.VariableNames;
        ncol = numel(mainCols);

        % 组统计：按 sample / 按 missingPct / overall
        G_sample = group_stats_1var_with_elapsed(Ti, 'sample');
        G_miss   = group_stats_1var_with_elapsed(Ti, 'missingPct');
        G_all    = overall_stats_with_elapsed(Ti);

        % 拼接写入的 cell 矩阵
        C = {};
        C = [C; table_to_cell_rows(Ti, ncol)];                  % 主表（含表头）
        C = [C; row_blank(ncol)];

        C = [C; row_fill(ncol, {'[统计] 按 sample 分组均值（psnr/ssim/elapsed）'})];
        C = [C; table_to_cell_rows(G_sample, ncol)];
        C = [C; row_blank(ncol)];

        C = [C; row_fill(ncol, {'[统计] 按 missingPct 分组均值（psnr/ssim/elapsed）'})];
        C = [C; table_to_cell_rows(G_miss, ncol)];
        C = [C; row_blank(ncol)];

        C = [C; row_fill(ncol, {'[统计] 全部样本总体均值（psnr/ssim/elapsed）'})];
        C = [C; table_to_cell_rows(G_all, ncol)];

        writecell(C, outXlsx, 'Sheet', sheetName, 'Range', 'A1');
    end
end

function write_mask_excel_by_lambda_with_elapsed(T, outXlsx)
    mustHaveCols(T, {'mode','lambda','sample','shape','maskid','psnr','ssim','elapsed'});

    lamVals = unique(T.lambda);
    lamVals = sort(lamVals);

    for i = 1:numel(lamVals)
        lam = lamVals(i);
        Ti  = T(abs(T.lambda - lam) < 1e-18, :);

        sheetName = ['lam_' val_to_tag(lam)];
        sheetName = safe_sheet_name(sheetName);

        mainCols = Ti.Properties.VariableNames;
        ncol = numel(mainCols);

        % 组统计：按 sample / 按 shape / 按 (shape,maskid) / overall
        G_sample = group_stats_1var_with_elapsed(Ti, 'sample');
        G_shape  = group_stats_1var_with_elapsed(Ti, 'shape');
        G_pair   = group_stats_2var_with_elapsed(Ti, 'shape', 'maskid');
        G_all    = overall_stats_with_elapsed(Ti);

        C = {};
        C = [C; table_to_cell_rows(Ti, ncol)];                  % 主表（含表头）
        C = [C; row_blank(ncol)];

        C = [C; row_fill(ncol, {'[统计] 按 sample 分组均值（psnr/ssim/elapsed）'})];
        C = [C; table_to_cell_rows(G_sample, ncol)];
        C = [C; row_blank(ncol)];

        % 你此前要求的“按 shape 统计两个指标平均值”：这里直接追加在 sample 统计之后
        C = [C; row_fill(ncol, {'[统计] 按 shape 分组均值（psnr/ssim/elapsed）'})];
        C = [C; table_to_cell_rows(G_shape, ncol)];
        C = [C; row_blank(ncol)];

        C = [C; row_fill(ncol, {'[统计] 按 (shape, maskid) 联合分组均值（psnr/ssim/elapsed）'})];
        C = [C; table_to_cell_rows(G_pair, ncol)];
        C = [C; row_blank(ncol)];

        C = [C; row_fill(ncol, {'[统计] 全部样本总体均值（psnr/ssim/elapsed）'})];
        C = [C; table_to_cell_rows(G_all, ncol)];

        writecell(C, outXlsx, 'Sheet', sheetName, 'Range', 'A1');
    end
end

function mustHaveCols(T, cols)
    for k = 1:numel(cols)
        assert(ismember(cols{k}, T.Properties.VariableNames), ...
            '表缺少列：%s', cols{k});
    end
end

function G = group_stats_1var_with_elapsed(T, varname)
% 输出列：varname, mean_psnr, mean_ssim, mean_elapsed, n
    g = T.(varname);
    [gid, levels] = findgroups(g);

    mpsnr = splitapply(@(x) mean(x,'omitnan'), T.psnr, gid);
    mssim = splitapply(@(x) mean(x,'omitnan'), T.ssim, gid);
    mt    = splitapply(@(x) mean(x,'omitnan'), T.elapsed, gid);
    n     = splitapply(@numel, T.psnr, gid);

    G = table(levels, mpsnr, mssim, mt, n, ...
        'VariableNames', {varname,'mean_psnr','mean_ssim','mean_elapsed','n'});
end

function G = group_stats_2var_with_elapsed(T, var1, var2)
% 输出列：var1, var2, mean_psnr, mean_ssim, mean_elapsed, n
    g1 = T.(var1);
    g2 = T.(var2);
    [gid, lev1, lev2] = findgroups(g1, g2);

    mpsnr = splitapply(@(x) mean(x,'omitnan'), T.psnr, gid);
    mssim = splitapply(@(x) mean(x,'omitnan'), T.ssim, gid);
    mt    = splitapply(@(x) mean(x,'omitnan'), T.elapsed, gid);
    n     = splitapply(@numel, T.psnr, gid);

    G = table(lev1, lev2, mpsnr, mssim, mt, n, ...
        'VariableNames', {var1,var2,'mean_psnr','mean_ssim','mean_elapsed','n'});
end

function G = overall_stats_with_elapsed(T)
% 输出列：group, mean_psnr, mean_ssim, mean_elapsed, n
    G = table( ...
        {'overall'}, ...
        mean(T.psnr,'omitnan'), ...
        mean(T.ssim,'omitnan'), ...
        mean(T.elapsed,'omitnan'), ...
        height(T), ...
        'VariableNames', {'group','mean_psnr','mean_ssim','mean_elapsed','n'});
end

function rows = table_to_cell_rows(T, ncol)
% 把 table 写成“带表头”的多行 cell，并补齐到 ncol 列
    vars = T.Properties.VariableNames;
    rows = cell(0, ncol);

    % header
    rows(end+1, :) = row_fill(ncol, vars);

    % data
    data = table2cell(T);
    for r = 1:size(data,1)
        row = cell(1, ncol);
        row(1:size(data,2)) = data(r,:);
        rows(end+1, :) = row;
    end
end

function row = row_fill(ncol, values)
    row = cell(1, ncol);
    k = min(ncol, numel(values));
    row(1:k) = values(1:k);
end

function row = row_blank(ncol)
    row = cell(1, ncol);
end

function tag = val_to_tag(v)
% 把数值转成文件夹/Sheet 可用 tag（如 1e-4 -> "1em4"，0.03 -> "0p03"）
    if isnan(v), tag = 'NaN'; return; end
    s = num2str(v, '%.6g');
    s = strrep(s, '.', 'p');
    s = strrep(s, '-', 'm');          % 负号（极少）
    s = strrep(s, 'e+', 'e');
    s = regexprep(s, 'e\-([0-9]+)', 'em$1');  % e-4 -> em4
    tag = s;
end

function name = safe_sheet_name(name)
% Excel sheet 名最长 31 字符，且不能含 : \ / ? * [ ]
    if isstring(name), name = char(name); end
    bad = {':','\','/','?','*','[',']'};
    for i = 1:numel(bad)
        name = strrep(name, bad{i}, '_');
    end
    if numel(name) > 31
        name = name(1:31);
    end
end
