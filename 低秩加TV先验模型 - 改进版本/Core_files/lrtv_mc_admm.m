function [X, out] = lrtv_mc_admm(Mobs, Omega, lambda_nuc, lambda_tv, opts)
% Low-Rank + TV (2D Matrix Completion) via ADMM / Split-Bregman
% HARD-PROJECTION version:
%   - 用硬约束 P_Omega(X)=P_Omega(M) 替代 0.5||P_Omega(X-M)||_F^2
%   - 每次 X-step 后执行：X = Mobs + (1-Omega).*X
%   - 近端阈值：tau = lambda * sigma1(Mobs)（固定，不随 mu 漂移）
%
% Omega: 1=观测, 0=缺失
% Mobs : Omega.*M（缺失处为 0）

if nargin < 5, opts = struct(); end

Omega   = logical(Omega);
Mobs    = double(Mobs);

% -------------------- ADMM/PCG 基本参数（mu1/mu2 仍是罚参数，不是阈值构造） --------------------
mu1      = get_opt(opts, 'mu1',      1e-3);
mu2      = get_opt(opts, 'mu2',      1e-3);
maxit    = get_opt(opts, 'maxit',    300);
tol      = get_opt(opts, 'tol',      1e-5);
cg_maxit = get_opt(opts, 'cg_maxit', 200);
cg_tol   = get_opt(opts, 'cg_tol',   5e-5);
verbose  = get_opt(opts, 'verbose',  1);
tv_model = get_opt(opts, 'tv_model', 'iso');

% -------------------- 三件套：自适应罚参数 + 过松弛 + 对偶阻尼 --------------------
mu_balance = get_opt(opts,'mu_balance',true);
tau_incr   = get_opt(opts,'tau_incr',2);
tau_decr   = get_opt(opts,'tau_decr',2);
mu_max     = get_opt(opts,'mu_max',1e6);
mu_min     = get_opt(opts,'mu_min',1e-6);
eta_pr_du  = get_opt(opts,'eta_pr_du',10);
alpha      = get_opt(opts,'over_relax',1.6);   % 过松弛
gamma_dual = get_opt(opts,'dual_damp',0.9);    % 对偶阻尼

% -------------------- 尺寸检查 --------------------
[m,n] = size(Mobs);
assert(isequal(size(Omega), [m,n]), 'Omega size mismatch.');

% -------------------- 用 Mobs 的最大奇异值构造 tau_nuc / tau_tv --------------------
try
    sigma1 = svds(Mobs, 1);
catch
    s = svd(Mobs, 'econ');
    sigma1 = s(1);
end

tau_nuc = lambda_nuc * sigma1;
tau_tv  = lambda_tv  * sigma1;

% -------------------- 初始化（并确保初值满足观测） --------------------
X = Mobs;                            % 先满足观测
W = X;
B1 = zeros(m,n);

[Gx, Gy] = grad2(X);
B2x = zeros(m,n);
B2y = zeros(m,n);

hist.pr_res = [];
hist.du_res = [];
hist.obj    = [];

for k = 1:maxit
    % =========================================================
    % 1) X-step: 解 (mu1 I + mu2 Δ) X = mu1(W-B1) + mu2 * (-div(G-B2))
    %    然后硬投影回观测集合：X_Omega = Mobs_Omega
    % =========================================================
    rhs  = mu1*(W - B1) + mu2 * ( -div2(Gx - B2x, Gy - B2y) );
    Afun = @(Z) apply_A_hard(Z, mu1, mu2);

    cg_tol_eff = max(cg_tol * min(1, 100/k), 1e-6);
    X = pcg2(Afun, rhs, cg_tol_eff, cg_maxit, X);

    % --- 硬投影（关键）：与 SVT_MC 的 “X = M + (1-Omega).*X” 同思想 ---
    X = Mobs + (~Omega).*X;

    % =========================================================
    % 2) Over-relaxation（建议对 X_bar 也投影一次，增强与“硬约束”一致性）
    % =========================================================
    X_bar = alpha*X + (1-alpha)*W;
    X_bar = Mobs + (~Omega).*X_bar;   % 让 W/G 看到的也满足观测

    % =========================================================
    % 3) W-step (SVT：核范数近端)  W = SVT(X_bar + B1, tau_nuc)
    % =========================================================
    W_old = W;
    W     = svt2(X_bar + B1, tau_nuc);

    % =========================================================
    % 4) G-step (TV prox)  G = prox_{tau_tv * TV}(∇X_bar + B2)
    % =========================================================
    [gx, gy] = grad2(X_bar);
    vx = gx + B2x;
    vy = gy + B2y;

    switch lower(tv_model)
        case 'aniso'
            Gx = soft(vx, tau_tv);
            Gy = soft(vy, tau_tv);
        case 'iso'
            mag   = sqrt(vx.^2 + vy.^2);
            scale = max(0, 1 - tau_tv ./ max(mag, eps));
            Gx = scale .* vx;
            Gy = scale .* vy;
        otherwise
            error('Unknown tv_model: %s', tv_model);
    end

    % =========================================================
    % 5) Dual update（对偶阻尼）
    % =========================================================
    B1  = B1  + gamma_dual*(X_bar - W);
    B2x = B2x + gamma_dual*(gx - Gx);
    B2y = B2y + gamma_dual*(gy - Gy);

    % =========================================================
    % 6) Monitor（这里 obj 仅作趋势参考：正则项）
    % =========================================================
    pr1 = norm(X_bar - W, 'fro');
    pr2 = norm(gx - Gx, 'fro') + norm(gy - Gy, 'fro');
    pr  = pr1 + pr2;

    du  = mu1 * norm(W - W_old, 'fro');

    % 约束型模型的主目标（仅正则项）：可用 W 的核范数 + X 的 TV 监控趋势
    obj = lambda_nuc * nucnorm2(W) + lambda_tv * tv_value(X, tv_model);

    hist.pr_res(end+1) = pr;
    hist.du_res(end+1) = du;
    hist.obj(end+1)    = obj;

    if verbose && mod(k,10)==0
        fprintf('[%3d] obj(reg)=%.6e |pr|=%.3e |du|=%.3e |cg_tol=%.1e\n', ...
                k, obj, pr, du, cg_tol_eff);
    end

    % =========================================================
    % 7) Adaptive mu（不影响 tau_nuc/tau_tv，它们已固定）
    % =========================================================
    if mu_balance
        if pr1 > eta_pr_du * du
            mu1 = min(mu1 * tau_incr, mu_max);
            B1  = B1 / tau_incr;
        elseif du > eta_pr_du * pr1
            mu1 = max(mu1 / tau_decr, mu_min);
            B1  = B1 * tau_decr;
        end

        if pr2 > eta_pr_du * du
            mu2 = min(mu2 * tau_incr, mu_max);
            B2x = B2x / tau_incr;
            B2y = B2y / tau_incr;
        elseif du > eta_pr_du * pr2
            mu2 = max(mu2 / tau_decr, mu_min);
            B2x = B2x * tau_decr;
            B2y = B2y * tau_decr;
        end
    end

    % 收敛判据（pr/du 都小）
    if max(pr, du) < tol
        if verbose
            fprintf('Converged at iter %d: pr=%.3e, du=%.3e\n', k, pr, du);
        end
        break;
    end
end

% -------------------- 输出 --------------------
out.hist        = hist;
out.sigma1_Mobs = sigma1;
out.tau_nuc     = tau_nuc;
out.tau_tv      = tau_tv;
out.mu1_final   = mu1;
out.mu2_final   = mu2;

end

% ============================= 辅助函数区 ===============================
function val = get_opt(opts, name, default)
if isfield(opts, name), val = opts.(name); else, val = default; end
end

function Z = apply_A_hard(X, mu1, mu2)
% A(X) = mu1*X + mu2*(-div(grad(X)))  （无 Omega 项）
[gx, gy] = grad2(X);
Z = mu1*X + mu2 * ( -div2(gx, gy) );
end

function X = pcg2(Afun, rhs, tol, maxit, x0)
[m,n] = size(rhs);
A_handle = @(v) vec( Afun( reshape(v, m, n) ) );
b = vec(rhs);
if nargin < 5 || isempty(x0), x0 = zeros(m,n); end
[xv,~] = pcg(A_handle, b, tol, maxit, [], [], vec(x0));
X = reshape(xv, m, n);
end

function [gx, gy] = grad2(X)
gx = circshift(X, -1, 1) - X;
gy = circshift(X, -1, 2) - X;
end

function d = div2(gx, gy)
gx_up   = circshift(gx, 1, 1);
gy_left = circshift(gy, 1, 2);
d = (gx - gx_up) + (gy - gy_left);
end

function Y = soft(X, tau)
Y = sign(X) .* max(abs(X) - tau, 0);
end

function Y = svt2(X, tau)
[U,S,V] = svd(X, 'econ');
s = diag(S);
s_shr = max(s - tau, 0);
Y = U * diag(s_shr) * V';
end

function s = nucnorm2(X)
s = sum(svd(X, 'econ'));
end

function v = tv_value(X, tv_model)
[gx, gy] = grad2(X);
switch lower(tv_model)
    case 'aniso'
        v = sum(abs(gx(:))) + sum(abs(gy(:)));
    case 'iso'
        v = sum( sqrt(gx(:).^2 + gy(:).^2) );
    otherwise
        error('Unknown tv_model.');
end
end

function y = vec(x), y = x(:); end
