function [X,it] = Sp_p_MC(M, Omega, mu, p, maxIter, epsStop)
% ============================================================
% Schatten-p (nonconvex) matrix completion in SVT-style (prox-grad)
%   min_X  0.5*||P_Omega(X - M)||_F^2 + tau * sum_i sigma_i(X)^p
%
% tau = mu * sigma1(M)   (same scaling spirit as your SVT_MC)
%
% Inputs:
%   M       : observed matrix (missing entries can be 0)
%   Omega   : 1=observed, 0=missing (logical/double)
%   mu      : threshold ratio (e.g., 0.05~0.2)
%   p       : Schatten-p exponent (recommend 0.8~0.95 for textures)
%   maxIter : max iterations
%   epsStop : stopping tol (missing-only)
%
% Output:
%   X       : completed matrix
% ============================================================

if nargin < 5, maxIter = 300; end
if nargin < 6, epsStop = 1e-4; end

Omega = (Omega ~= 0);
Miss  = ~Omega;

% --- scale tau like SVT ---
[~,S0,~] = svd(M,'econ');
sigma1 = S0(1,1);
tau    = mu * sigma1;

% init
X = M;                   % warm start from observed-filled (zeros in missing)

minIter = 5;

for it = 1:maxIter
    Xprev = X;

    % -------- gradient step for data term 0.5||PΩ(X-M)||^2  (step=1) --------
    Z = X - Omega .* (X - M);

    % -------- proximal step for Schatten-p via singular value shrink --------
    [U,S,V] = svd(Z,'econ');
    s = diag(S);
    for j = 1:numel(s)
        % prox: min (sigma - s_j)^2 + (2*tau)*sigma^p
        s(j) = solve_subproblem_12(s(j), 2*tau, p);
    end
    X = U*diag(s)*V';

    % -------- hard projection back to observed entries (fair baseline) --------
    X = M + Miss .* X;

    % -------- stopping: only check missing region --------
    dX = (X - Xprev) .* Miss;
    rel = norm(dX,'fro') / max(norm(Xprev.*Miss,'fro'), 1);
    if it >= minIter && rel < epsStop
        break;
    end
end
end


function sigma = solve_subproblem_12(alpha, lambda, p)
% min_{sigma>=0} (sigma-alpha)^2 + lambda*sigma^p

a = (lambda*p*(1-p)/2)^(1/(2-p)) + eps;
b = 2*a - 2*alpha + lambda*p*a^(p-1);

if b < 0
    sigma = 2*a;
    for i = 1:10
        f = 2*sigma - 2*alpha + lambda*p*sigma^(p-1);
        g = 2 + lambda*p*(p-1)*sigma^(p-2);
        sigma = sigma - f/g;
    end
    ob = sigma^2 - 2*sigma*alpha + lambda*sigma^p;
    if ob > 0
        sigma = 0;
    end
else
    sigma = 0;
end
end
