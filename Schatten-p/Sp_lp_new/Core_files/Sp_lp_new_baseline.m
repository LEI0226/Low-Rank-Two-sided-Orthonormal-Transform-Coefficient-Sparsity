function Xrec = Sp_lp_new_baseline(mask_image, mask, gamma, p2, maxIter, tol)
% ============================================================
% Sp-lp-new as PURE matrix completion baseline (missing-only)
%   min   sum sigma_i(X)^{p2}   (implemented by nonconvex shrink)
%   s.t.  P_Omega(X) = P_Omega(M)
%
% Inputs:
%   mask_image : observed image in [0,1], missing entries are 0
%   mask       : 1=observed, 0=missing (logical or 0/1)
%   gamma, p2  : parameters for singular value shrinkage
%   maxIter,tol
%
% Output:
%   Xrec : completed image in [0,1] domain
% ============================================================

if nargin < 6, tol = 1e-4; end
if nargin < 5, maxIter = 1000; end

mask = (mask ~= 0);

% transpose trick (keep consistent with original)
[nx, ny] = size(mask_image); transpose = 0;
if nx < ny
    transpose  = 1;
    mask_image = mask_image';
    mask       = mask';
    [nx, ny]   = size(mask_image);
end

idxObs  = find(mask==1);
idxMiss = find(mask~=1);
miss    = ~mask;

% ADMM params (keep close to author style)
miu = 0.01;
rho = 1.2;           % 1<rho<2
Sigma = zeros(nx,ny);
Z     = zeros(nx,ny);

% init: satisfy observation constraint
X = mask_image .* mask;

minIter = 5;

for it = 1:maxIter
    Xprev = X;
    Zprev = Z;

    % -------------------- X-update --------------------
    % unconstrained minimizer under (miu/2)||X - (Z - Sigma/miu)||_F^2
    N = Z - Sigma/miu;

    % project onto constraint set P_Omega(X)=P_Omega(M)
    X(idxMiss) = N(idxMiss);
    X(idxObs)  = mask_image(idxObs);

    % -------------------- Z-update --------------------
    G = X + Sigma/miu;
    [U,S,V] = svd(G,0);
    s = diag(S);
    for j = 1:length(s)
        s(j) = solve_subproblem_12(s(j), 2*gamma/miu, p2);
    end
    Z = U * diag(s) * V';

    % -------------------- Sigma-update --------------------
    Sigma = Sigma + miu*(X - Z);

    % -------------------- miu-update --------------------
    miu = miu * rho;

    % -------------------- stopping (after Z/Sigma) --------------------
    % (1) missing-only relative change
    dX   = (X - Xprev) .* miss;
    relX = norm(dX,'fro') / max(norm(Xprev.*miss,'fro'), 1);

    % (2) missing-only primal residual
    rpri = (X - Z) .* miss;
    pri  = norm(rpri,'fro') / max(norm(X.*miss,'fro'), 1);

    TOLL = max(relX, pri);

    if (it >= minIter) && (TOLL <= tol)
        break;
    end
end

if transpose == 1
    X = X.';
end

Xrec = X;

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
