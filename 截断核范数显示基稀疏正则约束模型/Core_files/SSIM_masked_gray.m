function ssim_masked = SSIM_masked_gray(Xfull, Xrecover, missing)
% 仅在缺失区域（missing=1）上计算局部 SSIM 的平均值
% 输入：
%   Xfull     — 原始灰度图（double）
%   Xrecover  — 恢复灰度图（double）
%   missing   — 掩码，1=缺失（需要评估的补全区域），0=观测
% 输出：
%   ssim_masked — 在缺失区域内对 ssimmap 的平均（标量）

% 保证数值范围在 [0,255]
Xfull    = max(min(double(Xfull),   255), 0);
Xrecover = max(min(double(Xrecover),255), 0);

% 计算 SSIM 的局部映射
[~, ssimmap] = ssim(Xrecover, Xfull, 'DynamicRange', 255);

% 仅在缺失区域统计均值
den = nnz(missing);
if den == 0
    ssim_masked = NaN;
else
    ssim_masked = sum(ssimmap(missing == 1), 'all') / den;
end
end
