%% ===============================================================
% split_hpo_TNNR_beta_rank_csv_to_excel_with_stats.m
%
% 目的（适配：hpo_TNNR_ADMM_MC_batch_gray_random_and_mask.m 的输出结构）：
% 1) 读取（每个参数组合一个 summary）：
%      outBase/random/<paramTag>/summary_random.csv
%      outBase/mask/<paramTag>/summary_mask.csv
% 2) 分别写成两个 Excel（一个 paramTag 一个 sheet，并在每个 sheet 末尾追加统计）：
%      outBase/random/summary_random_by_paramTag.xlsx
%      outBase/mask/summary_mask_by_paramTag.xlsx
%
% random（固定 paramTag 的 sheet 末尾追加 3 类统计）：
%   - 按 sample 分组：mean(psnr), mean(ssim), mean(timeSec), mean(it), n
%   - 按 missingPct 分组：mean(psnr), mean(ssim), mean(timeSec), mean(it), n
%   - overall：mean(psnr), mean(ssim), mean(timeSec), mean(it), n
%
% mask（固定 paramTag 的 sheet 末尾追加 4 类统计）：
%   - 按 sample 分组
%   - 按 shape 分组
%   - 按 (shape, maskFile) 联合分组
%   - overall
%
% 说明：
% - 适配你的 TNNR summary 列：
%     random: mode,beta,rank_r,sample,missingPct,sampRate,psnr,ssim,timeSec,it
%     mask:   mode,beta,rank_r,sample,shape,maskFile,missingPct,sampRate,psnr,ssim,timeSec,it
% - sheet 名最长 31 字符；会自动裁剪并做唯一化（防止裁剪后重名）
% - 依赖：MATLAB 支持 writecell（R2019a+ 通常可用）
%% ===============================================================

clear; clc; close all;

%% ---------------- 路径（按需修改：与第一段 HPO 脚本 outBase 一致） ----------------
outBase  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\Schatten-p\TRNN\out_hpo_r=1_betasearch';

outRandom = fullfile(outBase, 'random');
outMask   = fullfile(outBase, 'mask');

xlsx_random = fullfile(outRandom, 'summary_random_by_paramTag.xlsx');
xlsx_mask   = fullfile(outMask,   'summary_mask_by_paramTag.xlsx');

assert(exist(outRandom,'dir')==7, '找不到目录：%s', outRandom);
assert(exist(outMask,'dir')==7,   '找不到目录：%s', outMask);

%% ---------------- 收集所有 paramTag 下的 summary_*.csv ----------------
randCsvList = dir(fullfile(outRandom, '*', 'summary_random.csv'));
maskCsvList = dir(fullfile(outMask,   '*', 'summary_mask.csv'));

assert(~isempty(randCsvList), 'random 下没找到任何 summary_random.csv：%s', outRandom);
assert(~isempty(maskCsvList), 'mask 下没找到任何 summary_mask.csv：%s', outMask);

%% ---------------- random -> Excel（每 paramTag 一个 sheet + 追加统计） ----------------
if exist(xlsx_random,'file')==2, delete(xlsx_random); end
write_random_excel_by_paramTag(randCsvList, xlsx_random);

%% ---------------- mask -> Excel（每 paramTag 一个 sheet + 追加统计） ----------------
if exist(xlsx_mask,'file')==2, delete(xlsx_mask); end
write_mask_excel_by_paramTag(maskCsvList, xlsx_mask);

fprintf('✅ 完成。\n  random: %s\n  mask:   %s\n', xlsx_random, xlsx_mask);

%% ============================ local functions ============================

function write_random_excel_by_paramTag(csvList, outXlsx)
    used = containers.Map(); % sheetName 去重

    for i = 1:numel(csvList)
        csvPath  = fullfile(csvList(i).folder, csvList(i).name);
        paramTag = get_paramTag_from_folder(csvList(i).folder);

        T = readtable(csvPath);
        mustHaveCols(T, {'mode','beta','rank_r','sample','missingPct','psnr','ssim','timeSec','it'});

        % sheet 名：来自 paramTag（自动裁剪 + 唯一化）
        sheetName = safe_sheet_name(paramTag);
        sheetName = unique_sheet_name(sheetName, used);

        mainCols = T.Properties.VariableNames;
        ncol = numel(mainCols);

        % 统计：按 sample / 按 missingPct / overall
        G_sample = group_stats_1var_with_time_it(T, 'sample');
        G_miss   = group_stats_1var_with_time_it(T, 'missingPct');
        G_all    = overall_stats_with_time_it(T);

        C = {};
        C = [C; row_fill(ncol, mainCols)];                 % header
        C = [C; table_to_cell_rows(T, ncol)];              % data（含 header）
        C = [C; row_blank(ncol)];
        C = [C; row_fill(ncol, {['[统计] paramTag = ' paramTag]})];
        C = [C; row_blank(ncol)];
        C = [C; row_fill(ncol, {'[统计] 按 sample 分组均值（psnr/ssim/timeSec/it）'})];
        C = [C; table_to_cell_rows(G_sample, ncol)];
        C = [C; row_blank(ncol)];
        C = [C; row_fill(ncol, {'[统计] 按 missingPct 分组均值（psnr/ssim/timeSec/it）'})];
        C = [C; table_to_cell_rows(G_miss, ncol)];
        C = [C; row_blank(ncol)];
        C = [C; row_fill(ncol, {'[统计] overall（psnr/ssim/timeSec/it）'})];
        C = [C; table_to_cell_rows(G_all, ncol)];

        writecell(C, outXlsx, 'Sheet', sheetName, 'Range', 'A1');
        fprintf('[random] write sheet: %s  (%s)\n', sheetName, csvPath);
    end
end

function write_mask_excel_by_paramTag(csvList, outXlsx)
    used = containers.Map(); % sheetName 去重

    for i = 1:numel(csvList)
        csvPath  = fullfile(csvList(i).folder, csvList(i).name);
        paramTag = get_paramTag_from_folder(csvList(i).folder);

        T = readtable(csvPath);
        mustHaveCols(T, {'mode','beta','rank_r','sample','shape','maskFile','psnr','ssim','timeSec','it'});

        sheetName = safe_sheet_name(paramTag);
        sheetName = unique_sheet_name(sheetName, used);

        mainCols = T.Properties.VariableNames;
        ncol = numel(mainCols);

        % 统计：按 sample / 按 shape / 按 (shape,maskFile) / overall
        G_sample = group_stats_1var_with_time_it(T, 'sample');
        G_shape  = group_stats_1var_with_time_it(T, 'shape');
        G_pair   = group_stats_2var_with_time_it(T, 'shape', 'maskFile');
        G_all    = overall_stats_with_time_it(T);

        C = {};
        C = [C; row_fill(ncol, mainCols)];                 % header
        C = [C; table_to_cell_rows(T, ncol)];              % data（含 header）
        C = [C; row_blank(ncol)];
        C = [C; row_fill(ncol, {['[统计] paramTag = ' paramTag]})];
        C = [C; row_blank(ncol)];
        C = [C; row_fill(ncol, {'[统计] 按 sample 分组均值（psnr/ssim/timeSec/it）'})];
        C = [C; table_to_cell_rows(G_sample, ncol)];
        C = [C; row_blank(ncol)];
        C = [C; row_fill(ncol, {'[统计] 按 shape 分组均值（psnr/ssim/timeSec/it）'})];
        C = [C; table_to_cell_rows(G_shape, ncol)];
        C = [C; row_blank(ncol)];
        C = [C; row_fill(ncol, {'[统计] 按 (shape, maskFile) 联合分组均值（psnr/ssim/timeSec/it）'})];
        C = [C; table_to_cell_rows(G_pair, ncol)];
        C = [C; row_blank(ncol)];
        C = [C; row_fill(ncol, {'[统计] overall（psnr/ssim/timeSec/it）'})];
        C = [C; table_to_cell_rows(G_all, ncol)];

        writecell(C, outXlsx, 'Sheet', sheetName, 'Range', 'A1');
        fprintf('[mask]   write sheet: %s  (%s)\n', sheetName, csvPath);
    end
end

function mustHaveCols(T, cols)
    for k = 1:numel(cols)
        assert(ismember(cols{k}, T.Properties.VariableNames), ...
            '表缺少列：%s', cols{k});
    end
end

function G = group_stats_1var_with_time_it(T, varname)
% 输出列：varname, mean_psnr, mean_ssim, mean_timeSec, mean_it, n
% 修复 splitapply 潜在报错：gid 必须是 full 的正整数向量；过滤 gid==0
    g = normalize_group_var(T.(varname));
    [gid, ~] = findgroups(g);

    gid  = full(gid(:));
    keep = gid > 0;

    if ~any(keep)
        G = table([], [], [], [], [], [], ...
            'VariableNames', {varname,'mean_psnr','mean_ssim','mean_timeSec','mean_it','n'});
        return;
    end

    gid_k  = gid(keep);
    psnr_k = T.psnr(keep);
    ssim_k = T.ssim(keep);
    time_k = T.timeSec(keep);
    it_k   = T.it(keep);

    levels_k = splitapply(@(x) x(1), g(keep), gid_k);
    mpsnr = splitapply(@(x) mean(x,'omitnan'), psnr_k, gid_k);
    mssim = splitapply(@(x) mean(x,'omitnan'), ssim_k, gid_k);
    mt    = splitapply(@(x) mean(x,'omitnan'), time_k, gid_k);
    mit   = splitapply(@(x) mean(x,'omitnan'), it_k,   gid_k);
    n     = splitapply(@numel, psnr_k, gid_k);

    G = table(levels_k, mpsnr, mssim, mt, mit, n, ...
        'VariableNames', {varname,'mean_psnr','mean_ssim','mean_timeSec','mean_it','n'});
end

function G = group_stats_2var_with_time_it(T, var1, var2)
% 输出列：var1, var2, mean_psnr, mean_ssim, mean_timeSec, mean_it, n
% 修复 splitapply 潜在报错：gid 必须是 full 的正整数向量；过滤 gid==0
    g1 = normalize_group_var(T.(var1));
    g2 = normalize_group_var(T.(var2));
    [gid, ~, ~] = findgroups(g1, g2);

    gid  = full(gid(:));
    keep = gid > 0;

    if ~any(keep)
        G = table([], [], [], [], [], [], [], ...
            'VariableNames', {var1,var2,'mean_psnr','mean_ssim','mean_timeSec','mean_it','n'});
        return;
    end

    gid_k  = gid(keep);
    psnr_k = T.psnr(keep);
    ssim_k = T.ssim(keep);
    time_k = T.timeSec(keep);
    it_k   = T.it(keep);

    lev1_k = splitapply(@(x) x(1), g1(keep), gid_k);
    lev2_k = splitapply(@(x) x(1), g2(keep), gid_k);
    mpsnr  = splitapply(@(x) mean(x,'omitnan'), psnr_k, gid_k);
    mssim  = splitapply(@(x) mean(x,'omitnan'), ssim_k, gid_k);
    mt     = splitapply(@(x) mean(x,'omitnan'), time_k, gid_k);
    mit    = splitapply(@(x) mean(x,'omitnan'), it_k,   gid_k);
    n      = splitapply(@numel, psnr_k, gid_k);

    G = table(lev1_k, lev2_k, mpsnr, mssim, mt, mit, n, ...
        'VariableNames', {var1,var2,'mean_psnr','mean_ssim','mean_timeSec','mean_it','n'});
end

function G = overall_stats_with_time_it(T)
% 输出列：group, mean_psnr, mean_ssim, mean_timeSec, mean_it, n
    G = table( ...
        {'overall'}, ...
        mean(T.psnr,'omitnan'), ...
        mean(T.ssim,'omitnan'), ...
        mean(T.timeSec,'omitnan'), ...
        mean(T.it,  'omitnan'), ...
        height(T), ...
        'VariableNames', {'group','mean_psnr','mean_ssim','mean_timeSec','mean_it','n'});
end

function g = normalize_group_var(g)
% 把分组变量规整到：categorical / numeric（缺失统一）
    if iscellstr(g) || isstring(g)
        g = categorical(string(g));
    elseif iscategorical(g)
        % ok
    elseif isnumeric(g) || islogical(g)
        % numeric 直接用
    else
        g = categorical(string(g));
    end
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

function name = unique_sheet_name(name, used)
% 防止不同 paramTag 裁剪后重名：追加 _1,_2...
    base = name;
    if ~isKey(used, base)
        used(base) = 1;
        name = base;
        return;
    end
    k = used(base);
    while true
        cand = sprintf('%s_%d', base, k);
        cand = safe_sheet_name(cand);
        if numel(cand) > 31
            suf = sprintf('_%d', k);
            cand = [base(1:max(1,31-numel(suf))) suf];
        end
        if ~isKey(used, cand)
            used(base) = k + 1;
            used(cand) = 1;
            name = cand;
            return;
        end
        k = k + 1;
    end
end

function paramTag = get_paramTag_from_folder(folderPath)
% folderPath = ...\outBase\random\<paramTag>  或 ...\outBase\mask\<paramTag>
    [~, paramTag] = fileparts(folderPath);
end
