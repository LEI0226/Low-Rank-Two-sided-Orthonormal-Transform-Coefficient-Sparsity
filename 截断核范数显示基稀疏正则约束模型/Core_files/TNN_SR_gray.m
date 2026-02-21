%% ===============================================================
% ① 功能 | PURPOSE
%    灰度图像随机缺失补全 —— 截断核范数 + L1 稀疏正则 (TNN-SR)  
%    · 先用掩码生成缺失图  Xmiss  
%    · 外层迭代 r 次(默认 15) 逐步估计奇异向量子空间  
%    · 每次调用 TNN_admmAXB_L1 执行核范数-L1 低秩恢复  
%    · 计算缺失区域 PSNR 并返回
%
% ② 输入参数
%    matrix_pic   — 原始灰度图 (double)  
%    matrix_mask  — 逻辑掩码(1=已知,0=缺失)  
%    R            — 截断秩 r  
%    lambda       — L1 正则权重  
%    beta         — ADMM 惩罚系数
%
%    输出 (结构体 ret)
%    ret.Psnr     — 恢复图 PSNR  
%    ret.Xrecover — 恢复后图像, 已裁剪至 [0,255]
%
% ③ 内部调用
%    └─ TNN_admmAXB_L1.m   (一次 ADMM 低秩恢复)
%    └─ PSNR.m
% ===============================================================


function [ret] = TNN_SR_gray(matrix_pic,matrix_mask,R,lambda, beta) 

Xfull = matrix_pic;
mask = matrix_mask;
Xmiss = Xfull.*mask;

[m, n] = size(Xfull);
known = mask;

Xrecover = zeros(m,n); 
number_of_out_iter = 10;%SVD分解求X截断秩的外部循环最大为10次


X = Xmiss; % noisy dataX 是当前通道的带缺失图像；
M = X;%M 是当前的原始观测数据；
X_rec = zeros(size(Xmiss));%X_rec 用于记录每轮恢复结果。
for out_iter = 1:number_of_out_iter
    %out_iter
    [u, ~, v] = svd(X);
    A = u(:,1:R)'; B = v(:,1:R)';

    [X_rec(:,:,out_iter)] =TNN_admmAXB_L1(A,B,X,M,known,beta,lambda);
    
    if(out_iter>=2 && norm(X_rec(:,:,out_iter)-X_rec(:,:,out_iter-1),'fro')/norm(M,'fro')<0.01)
        X = X_rec(:,:,out_iter);
        break;
    end
    X = X_rec(:,:,out_iter);
end
Xrecover = X;

tem_recover=max(Xrecover(:,:,:),0);%裁剪像素值到合法范围 [0, 255]，避免负值或超出。
tem_recover = min(tem_recover,255);

% ===== 缺失区域掩码（1=缺失，0=观测） =====
missing = ones(size(mask)) - mask;

% PSNR （仅缺失区）
Psnr = PSNR(Xfull, tem_recover, missing); 

% SSIM （仅缺失区）
Ssim_local = SSIM_masked_gray(Xfull, tem_recover, missing);
Xrecover=max(Xrecover,0);
Xrecover = min(Xrecover,255);

ret.Psnr = Psnr;
ret.Xrecover = Xrecover;
ret.Ssim_local = Ssim_local;   % 新增：返回缺失区域的局部 SSIM 平均值
end
