%% ===============================================================
% 本脚本为截断核范数的ADMM优化器
% 【等价替换版】：不改变接口，但将所有涉及 rho 的运算都用
%                 1/rho := 0.01 * sigma1(Mobs)
%                 rho   := 1 / (0.01 * sigma1(Mobs))
% 做完全等价替换（即：/rho -> *inv_rho，rho* -> rho_eff*）
% ===============================================================

function [X, iterations] = TNN_admmAXB_L1(A, B, X, M, known, rho, lambda)

MAX_ITER = 200;

[m,n] = size(M);

N = X;
Y = zeros(m,n);
Z = Y;
W = rand(m,n);

AB = A'*B;
eeppss = 0.0001;

% 设置默认变换基：使用离散余弦基
B1 = dct_orthobasis(m);
B2 = dct_orthobasis(n);

% ======================= 计算等价替换所需的 inv_rho 与 rho_eff =======================
% 令 inv_rho = 1/rho := 0.01 * sigma1(Mobs)
try
    sigma1 = svds(double(M), 1);
catch
    s = svd(double(M), 'econ');
    sigma1 = s(1);
end
if sigma1 <= eps
    sigma1 = eps;  % 防止全零导致除零
end

inv_rho = 0.01 * sigma1;        % inv_rho = 1/rho
rho_eff = 1 / inv_rho;          % rho_eff = rho = 1/(0.01*sigma1)

% 说明：接口仍然保留输入 rho，但后续算法中不再使用“输入 rho”，而统一用 rho_eff / inv_rho
% =====================================================================================

for k = 1:MAX_ITER % 主 ADMM 迭代开始
    
    % =============================== X-update =================================
    % 原：tem = 1/2*(N - Y/rho + B1*(W + Z/rho)*B2');
    % 等价替换：Y/rho -> Y*inv_rho, Z/rho -> Z*inv_rho
    tem = 0.5 * ( N - Y*inv_rho + B1*(W + Z*inv_rho)*B2' );
    
    lastX = X;
    [u, sigma, v] = svd(tem);

    % 原：X = u*max(sigma - 1/rho/2, 0)*v';
    % 等价替换：1/rho -> inv_rho
    X = u * max(sigma - inv_rho/2, 0) * v';
    
    if (norm(X-lastX,'fro')/norm(M,'fro') < eeppss)
        break;
    end
    
    % =============================== W-update =================================
    % 原：temp = B1'*X*B2 - Z/rho;
    % 等价替换：Z/rho -> Z*inv_rho
    temp = B1' * X * B2 - Z*inv_rho;

    % 原：W = IFL_L1_Norm_solver(temp, rho/lambda);
    % 等价替换：rho -> rho_eff
    W = IFL_L1_Norm_solver(temp, rho_eff/lambda);
    
    % =============================== N-update =================================
    lastN = N;

    % 原：N = (Y + AB + rho*X) / rho;
    % 等价替换：rho -> rho_eff
    %      = (Y+AB)/rho_eff + X = X + inv_rho*(Y+AB)
    N = X + inv_rho*(Y + AB);

    % 观测投影（保持不变）
    N = M.*known + N.*(ones(size(N)) - known);
    
    if (norm(N-lastN,'fro')/norm(M,'fro') < eeppss)
        break;
    end
    
    % ============================ Y/Z-update ==================================
    if (norm(X-N,'fro')/norm(M,'fro') < eeppss)
        break;
    end

    % 原：Y = Y + rho*(X-N);
    % 等价替换：rho -> rho_eff
    Y = Y + rho_eff*(X - N);

    % 原：Z = Z + rho*(W - B1'*X*B2);
    % 等价替换：rho -> rho_eff
    Z = Z + rho_eff*(W - B1'*X*B2);
    
end

iterations = k;

end
