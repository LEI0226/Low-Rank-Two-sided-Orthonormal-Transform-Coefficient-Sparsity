%% ===============================================================
% export_TNNSR_results_to_excel.m  (ADD: by-shape mean at the end of "by_sample")
%
% 新增功能：
%   在 Excel 的 "by_sample" sheet 末尾追加一段：
%     [统计] 按 shape 分组均值（psnr/ssim/elapsed/n）
%
% 其余保持不变
% ===============================================================

clear; clc;

%% ------------------ 路径：按需修改 ------------------
outRoot = 'C:\模型代码\TNN截断核范数系列模型\投稿交大学报要求补充的模型源码\截断核范数显示基稀疏正则约束模型\output';

assert(exist(outRoot,'dir')==7, '找不到 outRoot：%s', outRoot);

csvPath  = fullfile(outRoot, 'summary_tnnsr.csv');
xlsxPath = fullfile(outRoot, 'summary_tnnsr.xlsx');
matPath  = fullfile(outRoot, 'summary_tnnsr.mat');

%% ------------------ 扫描 outRoot：sample/shape/*.mat ------------------
sampleDirsAll = dir(outRoot);
isSampleDir   = [sampleDirsAll.isdir] & ~ismember({sampleDirsAll.name},{'.','..'});
sampleDirs    = sampleDirsAll(isSampleDir);
assert(~isempty(sampleDirs), 'outRoot 下未找到任何样本子文件夹：%s', outRoot);

% 汇总容器
Sample   = {};
Shape    = {};
MaskID   = {};
MatFile  = {};
ImgName  = {};
MatName  = {};
Status   = {};   % 'ok' / 'fail'
ErrMsg   = {};

PSNRv    = [];
SSIMv    = [];
ElapsedV = [];
LambdaV  = [];
BetaV    = [];
Rv       = [];

for si = 1:numel(sampleDirs)
    sampleName = sampleDirs(si).name;
    samplePath = fullfile(outRoot, sampleName);

    shapeDirsAll = dir(samplePath);
    isShapeDir   = [shapeDirsAll.isdir] & ~ismember({shapeDirsAll.name},{'.','..'});
    shapeDirs    = shapeDirsAll(isShapeDir);

    if isempty(shapeDirs)
        warning('样本目录下无 shape 子文件夹：%s（跳过）', samplePath);
        continue;
    end

    for hi = 1:numel(shapeDirs)
        shapeName = shapeDirs(hi).name;
        shapePath = fullfile(samplePath, shapeName);

        mats = dir(fullfile(shapePath, '*.mat'));
        if isempty(mats)
            warning('shape 目录下无 .mat：%s（跳过）', shapePath);
            continue;
        end

        for mi = 1:numel(mats)
            fName = mats(mi).name;
            fPath = fullfile(shapePath, fName);

            % 解析 maskid：默认格式 <sampleName>__<maskStem>.mat
            [~, stem, ~] = fileparts(fName);
            maskid = '';
            if contains(stem, '__')
                parts = split(stem, '__');
                if numel(parts) >= 2
                    maskid = parts{2};
                else
                    maskid = stem;
                end
            else
                maskid = stem;
            end

            % 读结果
            S = load(fPath);

            % 默认值
            psnrVal = NaN; ssimVal = NaN; elapVal = NaN;
            lamVal  = NaN; betVal  = NaN; rVal   = NaN;
            imgName = '';  matName = '';  errMsg = '';

            if isfield(S,'imgName'), imgName = S.imgName; end
            if isfield(S,'matName'), matName = S.matName; end
            if isfield(S,'elapsed'), elapVal = S.elapsed; end
            if isfield(S,'lambda'),  lamVal  = S.lambda;  end
            if isfield(S,'beta'),    betVal  = S.beta;    end
            if isfield(S,'r'),       rVal    = S.r;       end

            if isfield(S,'Psnr')
                psnrVal = S.Psnr;
                if isfield(S,'Ssim_local')
                    ssimVal = S.Ssim_local;
                end
                status = 'ok';
            else
                status = 'fail';
                if isfield(S,'errMsg')
                    errMsg = S.errMsg;
                else
                    errMsg = 'unknown error (no Psnr field)';
                end
            end

            % 追加一行
            Sample{end+1,1}  = sampleName;
            Shape{end+1,1}   = shapeName;
            MaskID{end+1,1}  = maskid;
            MatFile{end+1,1} = fName;
            ImgName{end+1,1} = imgName;
            MatName{end+1,1} = matName;
            Status{end+1,1}  = status;
            ErrMsg{end+1,1}  = errMsg;

            PSNRv(end+1,1)    = psnrVal;
            SSIMv(end+1,1)    = ssimVal;
            ElapsedV(end+1,1) = elapVal;
            LambdaV(end+1,1)  = lamVal;
            BetaV(end+1,1)    = betVal;
            Rv(end+1,1)       = rVal;
        end
    end
end

T = table(Sample, Shape, MaskID, MatFile, ImgName, MatName, Status, ErrMsg, ...
          PSNRv, SSIMv, ElapsedV, LambdaV, BetaV, Rv, ...
          'VariableNames', {'sample','shape','maskid','matfile','imgName','matName','status','errMsg', ...
                            'psnr','ssim','elapsed','lambda','beta','r'});

%% ------------------ 统计表：by_shape / by_sample / by_shape_mask / overall ------------------
T_ok = T(strcmp(T.status,'ok'), :); % 统计均值时一般只统计成功项

G_shape      = group_stats_1var(T_ok, 'shape');
G_sample     = group_stats_1var(T_ok, 'sample');
G_shape_mask = group_stats_2var(T_ok, 'shape', 'maskid');
G_overall    = overall_stats(T_ok);

%% ------------------ 保存：MAT / CSV ------------------
save(matPath, 'T', 'T_ok', 'G_shape', 'G_sample', 'G_shape_mask', 'G_overall');
writetable(T, csvPath);

%% ------------------ 保存：XLSX（新增：by_sample 末尾追加 shape 统计） ------------------
if exist(xlsxPath,'file')==2, delete(xlsxPath); end

writetable(T, xlsxPath, 'Sheet', safe_sheet_name('raw'),          'Range', 'A1');
writetable(G_shape, xlsxPath, 'Sheet', safe_sheet_name('by_shape'),'Range', 'A1');

% 先把 by_sample 写进去（从 A1）
sheetSample = safe_sheet_name('by_sample');
writetable(G_sample, xlsxPath, 'Sheet', sheetSample, 'Range', 'A1');

% 再把 “按 shape 统计均值” 追加到 by_sample 末尾（紧跟在样本统计下方）
% 追加位置：G_sample 的行数 + 3（空一行 + 标题行）
startRow = height(G_sample) + 3;
startCellTitle = sprintf('A%d', startRow);
writecell({'[统计] 按 shape 分组均值（psnr/ssim/elapsed/n）'}, xlsxPath, ...
          'Sheet', sheetSample, 'Range', startCellTitle);

startRow2 = startRow + 1;
startCellTable = sprintf('A%d', startRow2);
writetable(G_shape, xlsxPath, 'Sheet', sheetSample, 'Range', startCellTable);

% 其它 sheet 保持不变
writetable(G_shape_mask, xlsxPath, 'Sheet', safe_sheet_name('by_shape_mask'), 'Range', 'A1');
writetable(G_overall,    xlsxPath, 'Sheet', safe_sheet_name('overall'),       'Range', 'A1');

fprintf('✅ 汇总完成：\n  MAT : %s\n  CSV : %s\n  XLSX: %s\n', matPath, csvPath, xlsxPath);

%% ============================ local functions ============================

function G = group_stats_1var(T, varname)
% 输出：varname, mean_psnr, mean_ssim, mean_elapsed, n
    g = T.(varname);
    [gid, levels] = findgroups(g);

    mpsnr = splitapply(@(x) mean(x,'omitnan'), T.psnr, gid);
    mssim = splitapply(@(x) mean(x,'omitnan'), T.ssim, gid);
    melap = splitapply(@(x) mean(x,'omitnan'), T.elapsed, gid);
    n     = splitapply(@numel, T.psnr, gid);

    G = table(levels, mpsnr, mssim, melap, n, ...
        'VariableNames', {varname,'mean_psnr','mean_ssim','mean_elapsed','n'});
end

function G = group_stats_2var(T, var1, var2)
% 输出：var1, var2, mean_psnr, mean_ssim, mean_elapsed, n
    g1 = T.(var1);
    g2 = T.(var2);
    [gid, lev1, lev2] = findgroups(g1, g2);

    mpsnr = splitapply(@(x) mean(x,'omitnan'), T.psnr, gid);
    mssim = splitapply(@(x) mean(x,'omitnan'), T.ssim, gid);
    melap = splitapply(@(x) mean(x,'omitnan'), T.elapsed, gid);
    n     = splitapply(@numel, T.psnr, gid);

    G = table(lev1, lev2, mpsnr, mssim, melap, n, ...
        'VariableNames', {var1,var2,'mean_psnr','mean_ssim','mean_elapsed','n'});
end

function G = overall_stats(T)
% 输出：group, mean_psnr, mean_ssim, mean_elapsed, n
    G = table( ...
        {'overall'}, ...
        mean(T.psnr,'omitnan'), ...
        mean(T.ssim,'omitnan'), ...
        mean(T.elapsed,'omitnan'), ...
        height(T), ...
        'VariableNames', {'group','mean_psnr','mean_ssim','mean_elapsed','n'});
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
