% ---------------------------------------------------------------
%  admmAXB_L1_nuclear  (MINIMAL MOD - redefine 1/rho)
%
%  目的：在双 DCT 显示基约束下，用 ADMM 求解
%        min_{X,W} ||X||_* + lambda||W||_1
%        s.t.      W = B1' X B2,   P_Omega(X)=P_Omega(M)
%
%  【最小修改点】
%    - 不改变接口：仍保留输入 rho
%    - 仅将所有出现的 (1/rho) 用 inv_rho 替代，其中
%         inv_rho := 0.01 * sigma1(Mobs)
%      （sigma1(Mobs) 为观测矩阵 M（缺失处为0）的最大奇异值）
%    - 其余保持不变：包括稀疏阈值仍用 lambda/rho（不改）
% ---------------------------------------------------------------

function [X, iterations] = admmAXB_L1_nuclear(X, M, known, rho, lambda)

MAX_ITER = 200;
[m,n] = size(M);

Z = zeros(m,n);
W = rand(m,n);

% 使用正交 DCT 变换基
B1 = dct_orthobasis(m);
B2 = dct_orthobasis(n);

eeppss = 1e-4;

% ======================= <<< MINIMAL MOD(1): 定义 inv_rho = 1/rho =======================
try
    sigma1 = svds(double(M), 1);
catch
    s = svd(double(M), 'econ');
    sigma1 = s(1);
end
if sigma1 <= eps
    sigma1 = eps; % 防止全零导致 inv_rho=0
end
inv_rho = 0.01 * sigma1;   % <<< 令 1/rho := 0.01*sigma1(Mobs)
% =======================================================================================

for k = 1:MAX_ITER
    lastX = X;

    % -------------------- X-update (SVT on singular values) --------------------
    % 原：Tinv = B1 * (W + Z/rho) * B2'
    % 替换：Z/rho -> Z*inv_rho
    Tinv = B1 * (W + Z*inv_rho) * B2';

    [U, S, V] = svd(Tinv, 'econ');
    s = diag(S);

    % 原：s = max(s - tau_nuc, 0); 其中 tau_nuc=0.01*sigma1(M)
    % 这里等价于：阈值直接使用 inv_rho
    s = max(s - inv_rho, 0);

    X = U * diag(s) * V';

    % Projection: 保持观测区域一致（硬约束）
    X = X .* ~known + M .* known;

    % -------------------- W-update (L1 soft-threshold) -------------------------
    TX   = B1' * X * B2;          % T(X)
    % 原：temp = TX - Z/rho
    % 替换：Z/rho -> Z*inv_rho
    temp = TX - Z*inv_rho;

    % 稀疏阈值
    W = sign(temp) .* max(abs(temp) - lambda*inv_rho, 0);

    % -------------------- Dual update -----------------------------------------
    Z = Z + rho * (W - TX);

    % -------------------- Stopping rule ---------------------------------------
    if k > 10 && norm(X - lastX, 'fro') / norm(M, 'fro') < eeppss
        break;
    end
end

iterations = k;
end
