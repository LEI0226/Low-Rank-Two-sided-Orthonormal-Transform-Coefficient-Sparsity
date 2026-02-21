%% ===============================================================
% split_hpo_Sp_lp_gamma_p_csv_to_excel_with_stats.m
%
% ✅ 适配更新后的 hpo_Sp_lp_gamma_p.m（新增 maxIter 作为寻优维度）
%
% 目标：
% 1) 读取：
%      outBase/random/summary_random.csv
%      outBase/mask/summary_mask.csv
% 2) 分别写成两个 Excel：
%      outBase/random/summary_random_by_gamma_p_it.xlsx
%      outBase/mask/summary_mask_by_gamma_p_it.xlsx
% 3) ✅ 每个 (gamma,p,maxIter) 一个 sheet，并在每个 sheet 末尾追加统计。
%
% random（固定 gamma,p,maxIter 的 sheet 末尾追加 3 类统计）：
%   - 按 sample 分组：mean(psnr), mean(ssim), mean(timeSec), n
%   - 按 missingPct 分组：mean(psnr), mean(ssim), mean(timeSec), n
%   - overall：mean(psnr), mean(ssim), mean(timeSec), n
%
% mask（固定 gamma,p,maxIter 的 sheet 末尾追加 4 类统计）：
%   - 按 sample 分组
%   - 按 shape 分组
%   - 按 (shape, maskid) 联合分组
%   - overall
%
% 说明：
% - 适配你的 HPO 输出列：
%     random: mode,gamma,p,maxIter,sample,missingPct,psnr,ssim,timeSec
%     mask:   mode,gamma,p,maxIter,sample,shape,maskid,missRate,psnr,ssim,timeSec
% - 依赖：MATLAB 支持 writecell（R2019a+ 通常可用）
% ===============================================================

clear; clc;

%% ---------------- 路径（按需修改：与 hpo_Sp_lp_gamma_p.m 一致） ----------------
outBase  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\Schatten-p\Sp_lp\Sp_lp_HPO_gamma_p';

outRandom = fullfile(outBase, 'random');
outMask   = fullfile(outBase, 'mask');

csv_random = fullfile(outRandom, 'summary_random.csv');
csv_mask   = fullfile(outMask,   'summary_mask.csv');

xlsx_random = fullfile(outRandom, 'summary_random_by_gamma_p_it.xlsx');
xlsx_mask   = fullfile(outMask,   'summary_mask_by_gamma_p_it.xlsx');

assert(exist(csv_random,'file')==2, '找不到文件：%s', csv_random);
assert(exist(csv_mask,'file')==2,   '找不到文件：%s', csv_mask);

%% ---------------- 读取 CSV ----------------
T_random = readtable(csv_random);
T_mask   = readtable(csv_mask);

%% ---------------- random -> Excel（按 gamma,p,maxIter 分 sheet + 追加统计） ----------------
if exist(xlsx_random,'file')==2, delete(xlsx_random); end
write_random_excel_by_gamma_p_it(T_random, xlsx_random);

%% ---------------- mask -> Excel（按 gamma,p,maxIter 分 sheet + 追加统计） ----------------
if exist(xlsx_mask,'file')==2, delete(xlsx_mask); end
write_mask_excel_by_gamma_p_it(T_mask, xlsx_mask);

fprintf('✅ 完成。\n  random: %s\n  mask:   %s\n', xlsx_random, xlsx_mask);

%% ============================ local functions ============================

function write_random_excel_by_gamma_p_it(T, outXlsx)
    mustHaveCols(T, {'mode','gamma','p','maxIter','sample','missingPct','psnr','ssim','timeSec'});

    gVals  = sort(unique(T.gamma));
    pVals  = sort(unique(T.p));
    itVals = sort(unique(T.maxIter));

    for ii = 1:numel(itVals)
        it0 = itVals(ii);
        for gi = 1:numel(gVals)
            for pj = 1:numel(pVals)
                g0 = gVals(gi);
                p0 = pVals(pj);

                sel = eqtol(T.gamma, g0) & eqtol(T.p, p0) & eqtol(T.maxIter, it0);
                if ~any(sel), continue; end
                Ti = T(sel, :);

                % ✅ Sheet 名：g_xxx_p_xxx_it_xxx
                sheetName = ['g_' val_to_tag(g0) '_p_' val_to_tag(p0) '_it_' val_to_tag(it0)];
                sheetName = safe_sheet_name(sheetName);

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
    end
end

function write_mask_excel_by_gamma_p_it(T, outXlsx)
    mustHaveCols(T, {'mode','gamma','p','maxIter','sample','shape','maskid','missRate','psnr','ssim','timeSec'});

    gVals  = sort(unique(T.gamma));
    pVals  = sort(unique(T.p));
    itVals = sort(unique(T.maxIter));

    for ii = 1:numel(itVals)
        it0 = itVals(ii);
        for gi = 1:numel(gVals)
            for pj = 1:numel(pVals)
                g0 = gVals(gi);
                p0 = pVals(pj);

                sel = eqtol(T.gamma, g0) & eqtol(T.p, p0) & eqtol(T.maxIter, it0);
                if ~any(sel), continue; end
                Ti = T(sel, :);

                % ✅ Sheet 名：g_xxx_p_xxx_it_xxx
                sheetName = ['g_' val_to_tag(g0) '_p_' val_to_tag(p0) '_it_' val_to_tag(it0)];
                sheetName = safe_sheet_name(sheetName);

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
    end
end

function mustHaveCols(T, cols)
    for k = 1:numel(cols)
        assert(ismember(cols{k}, T.Properties.VariableNames), ...
            '表缺少列：%s', cols{k});
    end
end

function tf = eqtol(x, v)
% CSV 读入后浮点可能有微小误差：用相对+绝对容差匹配
    tol = max(1e-12, 1e-9 * max(1, abs(v)));
    tf = abs(x - v) <= tol;
end

function G = group_stats_1var_with_time(T, varname)
% 输出列：varname, mean_psnr, mean_ssim, mean_timeSec, n
    g = T.(varname);
    [gid, levels] = findgroups(g);

    mpsnr = splitapply(@(x) mean(x,'omitnan'), T.psnr,    gid);
    mssim = splitapply(@(x) mean(x,'omitnan'), T.ssim,    gid);
    mtime = splitapply(@(x) mean(x,'omitnan'), T.timeSec, gid);
    n     = splitapply(@numel, T.psnr, gid);

    G = table(levels, mpsnr, mssim, mtime, n, ...
        'VariableNames', {varname,'mean_psnr','mean_ssim','mean_timeSec','n'});
end

function G = group_stats_2var_with_time(T, var1, var2)
% 输出列：var1, var2, mean_psnr, mean_ssim, mean_timeSec, n
    g1 = T.(var1);
    g2 = T.(var2);
    [gid, lev1, lev2] = findgroups(g1, g2);

    mpsnr = splitapply(@(x) mean(x,'omitnan'), T.psnr,    gid);
    mssim = splitapply(@(x) mean(x,'omitnan'), T.ssim,    gid);
    mtime = splitapply(@(x) mean(x,'omitnan'), T.timeSec, gid);
    n     = splitapply(@numel, T.psnr, gid);

    G = table(lev1, lev2, mpsnr, mssim, mtime, n, ...
        'VariableNames', {var1,var2,'mean_psnr','mean_ssim','mean_timeSec','n'});
end

function G = overall_stats_with_time(T)
% 输出列：group, mean_psnr, mean_ssim, mean_timeSec, n
    G = table( ...
        {'overall'}, ...
        mean(T.psnr,    'omitnan'), ...
        mean(T.ssim,    'omitnan'), ...
        mean(T.timeSec, 'omitnan'), ...
        height(T), ...
        'VariableNames', {'group','mean_psnr','mean_ssim','mean_timeSec','n'});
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
