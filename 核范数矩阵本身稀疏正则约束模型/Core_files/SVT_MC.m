function [X,it] = SVT_MC(M, Omega, mu, maxIter, eps)
if nargin<4, maxIter = 300; end
if nargin<5, eps     = 1e-4; end
% ---------- 仅一次 SVD --> σ₁ ----------
[~,S0,~] = svd(M,'econ');            % ★
lambda = mu * S0(1,1); 


X = zeros(size(M));       % 初始解
for it = 1:maxIter
    Xprev = X;

    R = Omega .* (X - M);            % PΩ(X−M)
    Z = X - R;                       % Z = X - grad_f(X)

    [U,S,V] = svd(Z,'econ');
    s = max(diag(S) - lambda, 0);    % SVT
    X  = U*diag(s)*V';

    X  = M + (1-Omega).*X;           % 投影回观测像素


    if norm(X - Xprev,'fro')/norm(M,'fro') < eps
        break;
    end
end
end