%% ===============================================================
%本脚本为截断核范数的ADMM优化器
% ① 功能 | PURPOSE
%    ADMM 解   min_X,W  ‖X‖_*  + λ‖W‖₁  
%              s.t.     X = B1 W B2',   PΩ(X)=PΩ(M)  
%    其中 B1,B2 为正交 DCT 基，实现双线性显示基约束。
%
% ② 输入 / 输出
%    输入 :  A,B — 奇异向量子空间(来自外层),  
%            X   — 初始矩阵,  M — 观测矩阵,  
%            known — 观测掩码,  rho — 惩罚系数, lambda — L1 权重  
%    输出 :  X           — 迭代后恢复矩阵  
%            iterations  — 实际迭代次数 (≤200)
%
% ③ 内部步骤
%    • X-update : 奇异值软阈值 + 观测投影  
%    • W-update : L1 逐元素软阈值  
%    • Z-update : 对偶变量更新  
%    • 收敛判断 : 相对 Frobenius 误差 < 1e-4
% ===============================================================


function [ X,iterations] = TNN_admmAXB_L1( A,B,X,M,known,rho,lambda)

% solve  minimize ||X||_*-trace(A*X*B')

MAX_ITER = 200;

[m,n] = size(M);
%r = size(A,1);

N = X;
Y = zeros(m,n);
Z = Y;
W = rand(m,n);

%eigX = svd(X);

AB = A'*B;
%BA = B'*A;
eeppss = 0.0001;
% 设置默认变换基：使用离散余弦基
B1 = dct_orthobasis(m);   
B2 = dct_orthobasis(n);

for k = 1:MAX_ITER %主 ADMM 迭代开始。
    
    % X-update
    tem = 1/2*(N - Y/rho+B1*(W+Z/rho)*B2');    
    lastX = X;
    [u,sigma,v] = svd(tem);
    X = u*max(sigma-1/rho/2,0)*v';
    
    if(norm(X-lastX,'fro')/norm(M,'fro')<eeppss)
        break;
    end
    
    %W-update
    temp = B1'*X*B2-Z/rho;%mirt_dctn隐形变换
    W = IFL_L1_Norm_solver(temp, rho/lambda );%L1 正则项 + 二次项的最优化问题
    
    %N-update
    lastN = N;
    N = (Y+AB+rho*X)/rho;
    N = M.*known + N.*(ones(size(N))-known);
    
    if(norm(N-lastN,'fro')/norm(M,'fro')<eeppss)
        break;
    end
    
    %Y-update
    if(norm(X-N,'fro')/norm(M,'fro')<eeppss)
        break;
    end
    Y = Y+rho*(X-N);
    Z = Z+rho*(W-B1'*X*B2);
    
end

iterations = k;

end
