%% ===============================================================
% split_hpo_IRNN_csv_to_excel_with_stats.m
%
% ✅ 改进点（你提到 mask 模式下 “IRNN_fun_lp_g_0p35_rho_0p5_ls_3” sheet 总结不够好）
% 1) 对 mask sheet：在“原始数据表”前面新增【总览区（Overview）】：
%    - 数据量、样本数、shape 数、maskFile 数
%    - overall 的 mean/median(psnr, ssim, timeSec)
%    - Top-3 / Bottom-3（按 psnr）条目（sample/shape/maskFile/missingPct/psnr/ssim/time）
%    - 按 shape 汇总并排序：mean_psnr/mean_ssim/mean_timeSec/n
%    - 按 (shape, maskFile) 汇总并排序：Top-10 mean_psnr
%
% 2) 修复 splitapply 报错：统一过滤 gid==0（缺失组），并保证 gid 为 full 正整数向量
%
% 说明：
% - 适配你的 IRNN summary 列：
%     random: mode,fun,gamma,lambda_rho,lambdaScale,sample,missingPct,sampRate,psnr,ssim,timeSec
%     mask:   mode,fun,gamma,lambda_rho,lambdaScale,sample,shape,maskFile,missingPct,sampRate,psnr,ssim,timeSec
% - sheet 名最长 31 字符；会自动裁剪并做唯一化处理
% - 依赖：MATLAB 支持 writecell（R2019a+ 通常可用）
%% ===============================================================

clear; clc;

%% ---------------- 路径（按需修改：与 HPO 脚本 outBase 一致） ----------------
outBase  = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\IRNN（Iteratively Reweighted Nuclear Norm）\Iteratively-Reweighted-Nuclear-Norm-Minimization\out_hpo';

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
        mustHaveCols(T, {'mode','fun','gamma','lambda_rho','lambdaScale','sample','missingPct','psnr','ssim','timeSec'});

        % sheet 名（来自 paramTag；自动裁剪+唯一）
        sheetName = safe_sheet_name(paramTag);
        sheetName = unique_sheet_name(sheetName, used);

        mainCols = T.Properties.VariableNames;
        ncol = numel(mainCols);

        % 统计：按 sample / 按 missingPct / overall
        G_sample = group_stats_1var_with_time(T, 'sample');
        G_miss   = group_stats_1var_with_time(T, 'missingPct');
        G_all    = overall_stats_with_time(T);

        C = {};
        C = [C; row_fill(ncol, mainCols)];                 % header
        C = [C; table_to_cell_rows(T, ncol)];              % data（含 header）
        C = [C; row_blank(ncol)];
        C = [C; row_fill(ncol, {['[统计] paramTag = ' paramTag]})];
        C = [C; row_blank(ncol)];
        C = [C; row_fill(ncol, {'[统计] 按 sample 分组均值（psnr/ssim/timeSec）'})];
        C = [C; table_to_cell_rows(G_sample, ncol)];
        C = [C; row_blank(ncol)];
        C = [C; row_fill(ncol, {'[统计] 按 missingPct 分组均值（psnr/ssim/timeSec）'})];
        C = [C; table_to_cell_rows(G_miss, ncol)];
        C = [C; row_blank(ncol)];
        C = [C; row_fill(ncol, {'[统计] overall（psnr/ssim/timeSec）'})];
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
        mustHaveCols(T, {'mode','fun','gamma','lambda_rho','lambdaScale','sample','shape','maskFile','psnr','ssim','timeSec'});

        sheetName = safe_sheet_name(paramTag);
        sheetName = unique_sheet_name(sheetName, used);

        mainCols = T.Properties.VariableNames;
        ncol = numel(mainCols);

        % ---------- 统计：按 sample / 按 shape / 按 (shape,maskFile) / overall ----------
        G_sample = group_stats_1var_with_time(T, 'sample');
        G_shape  = group_stats_1var_with_time(T, 'shape');
        G_pair   = group_stats_2var_with_time(T, 'shape', 'maskFile');
        G_all    = overall_stats_with_time(T);

        % ---------- ✅ 新增：更“像总结”的 Overview ----------
        OV = mask_overview_block(T, paramTag);

        % ---------- ✅ 新增：shape / pair 的 Top 排名（更直观） ----------
        G_shape_sorted = sortrows(G_shape, 'mean_psnr', 'descend');
        if height(G_shape_sorted) > 0
            topShape = G_shape_sorted(1:min(10,height(G_shape_sorted)), :);
            botShape = G_shape_sorted(max(1,height(G_shape_sorted)-9):height(G_shape_sorted), :);
        else
            topShape = G_shape_sorted;
            botShape = G_shape_sorted;
        end

        G_pair_sorted = sortrows(G_pair, 'mean_psnr', 'descend');
        if height(G_pair_sorted) > 0
            topPair = G_pair_sorted(1:min(10,height(G_pair_sorted)), :);
        else
            topPair = G_pair_sorted;
        end

        % ---------- 拼装写入 ----------
        C = {};

        % 0) Overview（放最上面）
        C = [C; OV];
        C = [C; row_blank(ncol)];

        % 1) 原始数据
        C = [C; row_fill(ncol, {['[数据] paramTag = ' paramTag]})];
        C = [C; row_blank(ncol)];
        C = [C; row_fill(ncol, mainCols)];
        C = [C; table_to_cell_rows(T, ncol)];

        % 2) 原有统计块（保留）
        C = [C; row_blank(ncol)];
        C = [C; row_fill(ncol, {'[统计] 按 sample 分组均值（psnr/ssim/timeSec）'})];
        C = [C; table_to_cell_rows(G_sample, ncol)];

        C = [C; row_blank(ncol)];
        C = [C; row_fill(ncol, {'[统计] 按 shape 分组均值（psnr/ssim/timeSec）'})];
        C = [C; table_to_cell_rows(G_shape, ncol)];

        C = [C; row_blank(ncol)];
        C = [C; row_fill(ncol, {'[统计] 按 (shape, maskFile) 联合分组均值（psnr/ssim/timeSec）'})];
        C = [C; table_to_cell_rows(G_pair, ncol)];

        C = [C; row_blank(ncol)];
        C = [C; row_fill(ncol, {'[统计] overall（psnr/ssim/timeSec）'})];
        C = [C; table_to_cell_rows(G_all, ncol)];

        % 3) ✅ 更直观的排名块（尤其针对你说的 ls_3 sheet）
        C = [C; row_blank(ncol)];
        C = [C; row_fill(ncol, {'[排名] shape Top-10（按 mean_psnr 降序）'})];
        C = [C; table_to_cell_rows(topShape, ncol)];

        C = [C; row_blank(ncol)];
        C = [C; row_fill(ncol, {'[排名] shape Bottom-10（按 mean_psnr 升序）'})];
        C = [C; table_to_cell_rows(botShape, ncol)];

        C = [C; row_blank(ncol)];
        C = [C; row_fill(ncol, {'[排名] (shape, maskFile) Top-10（按 mean_psnr 降序）'})];
        C = [C; table_to_cell_rows(topPair, ncol)];

        writecell(C, outXlsx, 'Sheet', sheetName, 'Range', 'A1');
        fprintf('[mask]   write sheet: %s  (%s)\n', sheetName, csvPath);
    end
end

function OV = mask_overview_block(T, paramTag)
% 输出：一个 cell 矩阵（行数可变），宽度 ncol 需要外面补齐
% 这里先只输出“单列文本行”，由调用方 row_fill(ncol, {...}) 统一补齐
    ncol = numel(T.Properties.VariableNames);

    % 基本计数
    nRow   = height(T);
    nSamp  = numel(unique(string(T.sample)));
    nShape = numel(unique(string(T.shape)));
    nMask  = numel(unique(string(T.maskFile)));

    % overall mean/median
    mpsnr = mean(T.psnr, 'omitnan');
    mssim = mean(T.ssim, 'omitnan');
    mt    = mean(T.timeSec, 'omitnan');

    mdpsnr = median(T.psnr, 'omitnan');
    mdssim = median(T.ssim, 'omitnan');
    mdt    = median(T.timeSec, 'omitnan');

    % Top/Bottom K（按 psnr）
    T2 = T;
    T2.sample   = string(T2.sample);
    T2.shape    = string(T2.shape);
    T2.maskFile = string(T2.maskFile);

    T2 = sortrows(T2, 'psnr', 'descend');
    K = 3;
    topK = T2(1:min(K,height(T2)), {'sample','shape','maskFile','missingPct','psnr','ssim','timeSec'});
    botK = T2(max(1,height(T2)-K+1):height(T2), {'sample','shape','maskFile','missingPct','psnr','ssim','timeSec'});
    botK = sortrows(botK, 'psnr', 'ascend');

    % 组装
    OV = {};
    OV = [OV; row_fill(ncol, {['[总览|MASK] paramTag = ' paramTag]})];
    OV = [OV; row_fill(ncol, {sprintf('rows=%d | #sample=%d | #shape=%d | #maskFile=%d', nRow, nSamp, nShape, nMask)})];
    OV = [OV; row_fill(ncol, {sprintf('overall mean:   psnr=%.4f | ssim=%.4f | timeSec=%.4f', mpsnr, mssim, mt)})];
    OV = [OV; row_fill(ncol, {sprintf('overall median: psnr=%.4f | ssim=%.4f | timeSec=%.4f', mdpsnr, mdssim, mdt)})];

    OV = [OV; row_blank(ncol)];
    OV = [OV; row_fill(ncol, {'[总览] Top-3 条目（按 psnr 降序）: sample / shape / maskFile / missingPct / psnr / ssim / timeSec'})];
    OV = [OV; table_to_cell_rows(topK, ncol)];

    OV = [OV; row_blank(ncol)];
    OV = [OV; row_fill(ncol, {'[总览] Bottom-3 条目（按 psnr 升序）: sample / shape / maskFile / missingPct / psnr / ssim / timeSec'})];
    OV = [OV; table_to_cell_rows(botK, ncol)];
end

function mustHaveCols(T, cols)
    for k = 1:numel(cols)
        assert(ismember(cols{k}, T.Properties.VariableNames), ...
            '表缺少列：%s', cols{k});
    end
end

function G = group_stats_1var_with_time(T, varname)
% 输出列：varname, mean_psnr, mean_ssim, mean_timeSec, n
% 修复：过滤 gid==0（缺失/未定义分组），并确保 gid 为 full 正整数向量
    g = T.(varname);
    g = normalize_group_var(g);

    [gid, ~] = findgroups(g);

    gid = full(gid(:));
    keep = gid > 0;

    if ~any(keep)
        G = table([], [], [], [], [], 'VariableNames', {varname,'mean_psnr','mean_ssim','mean_timeSec','n'});
        return;
    end

    gid_k = gid(keep);
    psnr_k = T.psnr(keep);
    ssim_k = T.ssim(keep);
    time_k = T.timeSec(keep);

    levels_k = splitapply(@(x) x(1), g(keep), gid_k);
    mpsnr = splitapply(@(x) mean(x,'omitnan'), psnr_k, gid_k);
    mssim = splitapply(@(x) mean(x,'omitnan'), ssim_k, gid_k);
    mt    = splitapply(@(x) mean(x,'omitnan'), time_k, gid_k);
    n     = splitapply(@numel, psnr_k, gid_k);

    G = table(levels_k, mpsnr, mssim, mt, n, ...
        'VariableNames', {varname,'mean_psnr','mean_ssim','mean_timeSec','n'});
end

function G = group_stats_2var_with_time(T, var1, var2)
% 输出列：var1, var2, mean_psnr, mean_ssim, mean_timeSec, n
% 修复：过滤 gid==0（任一分组变量缺失都会导致 gid==0）
    g1 = normalize_group_var(T.(var1));
    g2 = normalize_group_var(T.(var2));

    [gid, ~, ~] = findgroups(g1, g2);

    gid = full(gid(:));
    keep = gid > 0;

    if ~any(keep)
        G = table([], [], [], [], [], [], 'VariableNames', {var1,var2,'mean_psnr','mean_ssim','mean_timeSec','n'});
        return;
    end

    gid_k  = gid(keep);
    psnr_k = T.psnr(keep);
    ssim_k = T.ssim(keep);
    time_k = T.timeSec(keep);

    lev1_k = splitapply(@(x) x(1), g1(keep), gid_k);
    lev2_k = splitapply(@(x) x(1), g2(keep), gid_k);

    mpsnr = splitapply(@(x) mean(x,'omitnan'), psnr_k, gid_k);
    mssim = splitapply(@(x) mean(x,'omitnan'), ssim_k, gid_k);
    mt    = splitapply(@(x) mean(x,'omitnan'), time_k, gid_k);
    n     = splitapply(@numel, psnr_k, gid_k);

    G = table(lev1_k, lev2_k, mpsnr, mssim, mt, n, ...
        'VariableNames', {var1,var2,'mean_psnr','mean_ssim','mean_timeSec','n'});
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

function G = overall_stats_with_time(T)
% 输出列：group, mean_psnr, mean_ssim, mean_timeSec, n
    G = table( ...
        {'overall'}, ...
        mean(T.psnr,'omitnan'), ...
        mean(T.ssim,'omitnan'), ...
        mean(T.timeSec,'omitnan'), ...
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
