%% ===============================================================
%  split_hpo_Sp_lp_new_csv_to_excel_with_stats.m
%
%  目的（适配：hpo_Sp_lp_new_gamma_p1_p2.m 的输出结构）：
%  1) 读取：
%       outBase/random/summary_random.csv
%       outBase/mask/summary_mask.csv
%  2) 分别写成两个 Excel：
%       outBase/random/summary_random_by_params.xlsx
%       outBase/mask/summary_mask_by_params.xlsx
%     且每个 (gamma,p1,p2,maxIter) 一个 sheet，并在每个 sheet 末尾追加统计。
%
%  random（固定一组参数的 sheet 末尾追加 3 类统计）：
%    - 按 sample 分组：mean(psnr), mean(ssim), mean(timeSec), n
%    - 按 missingPct 分组：mean(psnr), mean(ssim), mean(timeSec), n
%    - overall：mean(psnr), mean(ssim), mean(timeSec), n
%
%  mask（固定一组参数的 sheet 末尾追加 4 类统计）：
%    - 按 sample 分组
%    - 按 shape 分组
%    - 按 (shape, maskid) 联合分组
%    - overall
%
%  说明：
%  - 适配你的 HPO 输出列：
%      random: mode,gamma,p1,p2,maxIter,sample,missingPct,psnr,ssim,timeSec
%      mask:   mode,gamma,p1,p2,maxIter,sample,shape,maskid,missRate,psnr,ssim,timeSec
%  - 依赖：MATLAB 支持 writecell（R2019a+ 通常可用）
% ===============================================================

clear; clc;

%% ---------------- 路径（按需修改：与你的 HPO 脚本 outBase 一致） ----------------
outBase  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\Schatten-p\Sp_lp_new\Sp_lp_new_HPO_gamma_p1_p2';

outRandom = fullfile(outBase, 'random');
outMask   = fullfile(outBase, 'mask');

csv_random = fullfile(outRandom, 'summary_random.csv');
csv_mask   = fullfile(outMask,   'summary_mask.csv');

xlsx_random = fullfile(outRandom, 'summary_random_by_params.xlsx');
xlsx_mask   = fullfile(outMask,   'summary_mask_by_params.xlsx');

assert(exist(csv_random,'file')==2, '找不到文件：%s', csv_random);
assert(exist(csv_mask,'file')==2,   '找不到文件：%s', csv_mask);

%% ---------------- 读取 CSV ----------------
T_random = readtable(csv_random);
T_mask   = readtable(csv_mask);

%% ---------------- random -> Excel（按 (gamma,p1,p2,maxIter) 分 sheet + 追加统计） ----------------
if exist(xlsx_random,'file')==2, delete(xlsx_random); end
write_random_excel_by_params(T_random, xlsx_random);

%% ---------------- mask -> Excel（按 (gamma,p1,p2,maxIter) 分 sheet + 追加统计） ----------------
if exist(xlsx_mask,'file')==2, delete(xlsx_mask); end
write_mask_excel_by_params(T_mask, xlsx_mask);

fprintf('✅ 完成。\n  random: %s\n  mask:   %s\n', xlsx_random, xlsx_mask);

%% ============================ local functions ============================

function write_random_excel_by_params(T, outXlsx)
    mustHaveCols(T, {'mode','gamma','p1','p2','maxIter','sample','missingPct','psnr','ssim','timeSec'});

    paramCols = {'gamma','p1','p2','maxIter'};
    U = unique(T(:,paramCols));
    U = sortrows(U, paramCols);

    for k = 1:height(U)
        g  = U.gamma(k);
        p1 = U.p1(k);
        p2 = U.p2(k);
        it = U.maxIter(k);

        Ti = slice_by_params(T, g, p1, p2, it);

        % sheet 名：加 Sxxx 前缀防止截断后重名
        keyShort  = sprintf('g%s_p1%s_p2%s_i%s', val_to_tag(g), val_to_tag(p1), val_to_tag(p2), val_to_tag(it));
        sheetName = safe_sheet_name(sprintf('S%03d_%s', k, keyShort));

        mainCols = Ti.Properties.VariableNames;
        ncol = numel(mainCols);

        % 统计：按 sample / 按 missingPct / overall
        G_sample = group_stats_1var_with_time(Ti, 'sample');
        G_miss   = group_stats_1var_with_time(Ti, 'missingPct');
        G_all    = overall_stats_with_time(Ti);

        C = {};
        C = [C; row_fill(ncol, mainCols)];                 % header
        C = [C; table_to_cell_rows(Ti, ncol)];             % data
        C = [C; row_blank(ncol)];

        C = [C; row_fill(ncol, {sprintf('[统计] 参数组：gamma=%g, p1=%g, p2=%g, maxIter=%g', g, p1, p2, it)})];
        C = [C; row_blank(ncol)];

        C = [C; row_fill(ncol, {'[统计] 按 sample 分组均值（psnr/ssim/timeSec）'})];
        C = [C; table_to_cell_rows(G_sample, ncol)];
        C = [C; row_blank(ncol)];

        C = [C; row_fill(ncol, {'[统计] 按 missingPct 分组均值（psnr/ssim/timeSec）'})];
        C = [C; table_to_cell_rows(G_miss, ncol)];
        C = [C; row_blank(ncol)];

        C = [C; row_fill(ncol, {'[统计] 全部样本总体均值（psnr/ssim/timeSec）'})];
        C = [C; table_to_cell_rows(G_all, ncol)];

        writecell(C, outXlsx, 'Sheet', sheetName, 'Range', 'A1');
    end
end

function write_mask_excel_by_params(T, outXlsx)
    mustHaveCols(T, {'mode','gamma','p1','p2','maxIter','sample','shape','maskid','missRate','psnr','ssim','timeSec'});

    paramCols = {'gamma','p1','p2','maxIter'};
    U = unique(T(:,paramCols));
    U = sortrows(U, paramCols);

    for k = 1:height(U)
        g  = U.gamma(k);
        p1 = U.p1(k);
        p2 = U.p2(k);
        it = U.maxIter(k);

        Ti = slice_by_params(T, g, p1, p2, it);

        keyShort  = sprintf('g%s_p1%s_p2%s_i%s', val_to_tag(g), val_to_tag(p1), val_to_tag(p2), val_to_tag(it));
        sheetName = safe_sheet_name(sprintf('S%03d_%s', k, keyShort));

        mainCols = Ti.Properties.VariableNames;
        ncol = numel(mainCols);

        % 统计：按 sample / 按 shape / 按 (shape,maskid) / overall
        G_sample = group_stats_1var_with_time(Ti, 'sample');
        G_shape  = group_stats_1var_with_time(Ti, 'shape');
        G_pair   = group_stats_2var_with_time(Ti, 'shape', 'maskid');
        G_all    = overall_stats_with_time(Ti);

        C = {};
        C = [C; row_fill(ncol, mainCols)];                 % header
        C = [C; table_to_cell_rows(Ti, ncol)];             % data
        C = [C; row_blank(ncol)];

        C = [C; row_fill(ncol, {sprintf('[统计] 参数组：gamma=%g, p1=%g, p2=%g, maxIter=%g', g, p1, p2, it)})];
        C = [C; row_blank(ncol)];

        C = [C; row_fill(ncol, {'[统计] 按 sample 分组均值（psnr/ssim/timeSec）'})];
        C = [C; table_to_cell_rows(G_sample, ncol)];
        C = [C; row_blank(ncol)];

        C = [C; row_fill(ncol, {'[统计] 按 shape 分组均值（psnr/ssim/timeSec）'})];
        C = [C; table_to_cell_rows(G_shape, ncol)];
        C = [C; row_blank(ncol)];

        C = [C; row_fill(ncol, {'[统计] 按 (shape, maskid) 联合分组均值（psnr/ssim/timeSec）'})];
        C = [C; table_to_cell_rows(G_pair, ncol)];
        C = [C; row_blank(ncol)];

        C = [C; row_fill(ncol, {'[统计] 全部样本总体均值（psnr/ssim/timeSec）'})];
        C = [C; table_to_cell_rows(G_all, ncol)];

        writecell(C, outXlsx, 'Sheet', sheetName, 'Range', 'A1');
    end
end

function Ti = slice_by_params(T, g, p1, p2, it)
% 用容差筛选，避免浮点误差导致取不到数据
    tol = 1e-18;
    Ti = T( abs(T.gamma   - g)  < tol & ...
            abs(T.p1      - p1) < tol & ...
            abs(T.p2      - p2) < tol & ...
            abs(T.maxIter - it) < tol, :);
end

function mustHaveCols(T, cols)
    for k = 1:numel(cols)
        assert(ismember(cols{k}, T.Properties.VariableNames), ...
            '表缺少列：%s', cols{k});
    end
end

function G = group_stats_1var_with_time(T, varname)
% 输出列：varname, mean_psnr, mean_ssim, mean_timeSec, n
    g = T.(varname);
    [gid, levels] = findgroups(g);

    mpsnr = splitapply(@(x) mean(x,'omitnan'), T.psnr, gid);
    mssim = splitapply(@(x) mean(x,'omitnan'), T.ssim, gid);
    mt    = splitapply(@(x) mean(x,'omitnan'), T.timeSec, gid);
    n     = splitapply(@numel, T.psnr, gid);

    G = table(levels, mpsnr, mssim, mt, n, ...
        'VariableNames', {varname,'mean_psnr','mean_ssim','mean_timeSec','n'});
end

function G = group_stats_2var_with_time(T, var1, var2)
% 输出列：var1, var2, mean_psnr, mean_ssim, mean_timeSec, n
    g1 = T.(var1);
    g2 = T.(var2);
    [gid, lev1, lev2] = findgroups(g1, g2);

    mpsnr = splitapply(@(x) mean(x,'omitnan'), T.psnr, gid);
    mssim = splitapply(@(x) mean(x,'omitnan'), T.ssim, gid);
    mt    = splitapply(@(x) mean(x,'omitnan'), T.timeSec, gid);
    n     = splitapply(@numel, T.psnr, gid);

    G = table(lev1, lev2, mpsnr, mssim, mt, n, ...
        'VariableNames', {var1,var2,'mean_psnr','mean_ssim','mean_timeSec','n'});
end

function G = overall_stats_with_time(T)
% 输出列：group, mean_psnr, mean_ssim, mean_timeSec, n
    G = table( ...
        {'overall'}, ...
        mean(T.psnr,'omitnan'), ...
        mean(T.ssim,'omitnan'), ...
        mean(T.timeSec,'omitnan'), ...
        height(T), ...
        'VariableNames', {'group','mean_psnr','mean_ssim','mean_timeSec','n'} );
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
% 把数值转成文件夹/Sheet 可用 tag（如 1e-5 -> "1em5"，0.03 -> "0p03"）
    if isnan(v), tag = 'NaN'; return; end
    s = num2str(v, '%.6g');
    s = strrep(s, '.', 'p');
    s = strrep(s, '-', 'm');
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
