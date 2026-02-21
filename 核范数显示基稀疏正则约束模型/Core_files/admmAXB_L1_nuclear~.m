% ---------------------------------------------------------------
%  admmAXB_L1_nuclear
%
%  目的：在双 DCT 显示基约束下，用 ADMM 求解
%        min_{X,W} ‖X‖_*  + λ‖W‖_1
%        s.t.      X = B1 * W * B2',   PΩ(X) = PΩ(M)
%
%  输入参数
%    X      — m×n  初始化矩阵（缺失处置零）
%    M      — m×n  观测矩阵（带缺失）
%    known  — m×n  逻辑掩码，1=已知像素
%    rho    — ADMM 惩罚系数 β
%    lambda — ℓ1 稀疏权重 λ
%
%  输出
%    X          — 完成补全后的矩阵
%    iterations — 实际迭代次数
%
%  核心步骤（每迭代）：
%    1) X-update：对  B1*(W+Z/ρ)*B2'  做奇异值软阈值，并回填观测像素
%    2) W-update：对  B1' * X * B2      做逐元素软阈值
%    3) Z-update：Z ← Z + ρ (W − B1'X B2)
%    4) 收敛判据：‖X−X_prev‖_F / ‖M‖_F < 1e-4 或迭代满 200 次
%
%  说明：B1、B2 为正交 DCT 基，保证 Parseval 性，算法同时利用
%        核范数低秩与 ℓ1 稀疏以恢复缺失像素。
% ---------------------------------------------------------------


function [ X,iterations] = admmAXB_L1_nuclear(X, M, known, rho, lambda)

MAX_ITER = 200;
[m,n] = size(M);

Z = zeros(m,n);
W = rand(m,n);

% 使用正交 DCT 变换基（或替换为 mirt_dctn 等）
B1 = dct_orthobasis(m);   
B2 = dct_orthobasis(n);

eeppss = 1e-4;

for k = 1:MAX_ITER
    lastX = X;
    % X-update (SVD收缩)
    % -------- X-update  (soft-threshold on singular values) ----------
    Tinv = B1 * (W + Z/rho) * B2';  % G(W + Z/β)
    tem = 0.5 * (Tinv); % ADMM 形式中的解耦平均项
    [U, S, V] = svd(Tinv, 'econ');
    S = diag(S);
    S = max(S - 1/rho, 0);
    X = U * diag(S) * V';
    % Projection: 保持观测区域一致
    X = X .* ~known + M .* known;

    
    % W-update (L1 soft-threshold)
    TX = B1' * X * B2;  % τ(X)
    temp = TX - Z/rho;
    W = sign(temp) .* max(abs(temp) - lambda/rho, 0);
    
    
    % Dual updates
    Z = Z + rho * (W - TX);
    
    % 收敛判断
    if k > 10 && norm(X - lastX, 'fro') / norm(M, 'fro') < eeppss
        break;
    end
end

iterations = k;
end
