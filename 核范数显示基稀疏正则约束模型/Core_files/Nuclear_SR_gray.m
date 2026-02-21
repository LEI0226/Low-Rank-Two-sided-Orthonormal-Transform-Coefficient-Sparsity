%%此脚本为核范数-双线性显示基，提供损坏像素支撑的低秩补全模型实现的核心代码

%一、功能描述：
%本函数是一个 低秩图像恢复（补全）核心模块，专用于 灰度图像 的 像素缺失重建，采用：
%核范数约束（Nuclear Norm）、双线性显示基约束（通过 DCT 实现）、L1 稀疏正则项

%二、输入参数说明（来自外部）：
%变量名	          类型	                     含义说明
%matrix_pic	      double[m×n]	             原始完整图像（单通道灰度）
%matrix_mask	  logical[m×n] 或 0/1矩阵	 掩码矩阵，值为 1 表示观测像素，0 表示缺失像素
%lambda	          double	                 稀疏正则化系数，用于控制解中 W 的稀疏程度
%beta	          double	                 ADMM 中惩罚项系数（增广拉格朗日项）

%三、调用的内部函数（子模块）
%被调用函数	                                    功能说明
%admmAXB_L1_nuclear(X, M, known, beta, lambda)	用 ADMM 求解核范数 + L1 正则化的低秩补全问题（核心优化器）
%PSNR(original, recovered, mask)	            自定义函数，用于根据缺失区域计算恢复图的 PSNR

%四、输出返回值
%字段名	            含义
%ret.Psnr	        恢复图像在缺失区域的 PSNR（Peak Signal-to-Noise Ratio）
%ret.Xrecover	    恢复后的图像矩阵，大小与原图一致，像素范围裁剪至 [0,255]


function [ret] = Nuclear_SR_gray(matrix_pic,matrix_mask,lambda, beta) 


Xfull = matrix_pic;
mask = matrix_mask;
X = Xfull.*mask;

known = mask;
M = X;%M 是当前的原始观测数据；
Xrecover = admmAXB_L1_nuclear(X,M,known,beta,lambda);



tem_recover=max(Xrecover(:,:,:),0);%裁剪像素值到合法范围 [0, 255]，避免负值或超出。
tem_recover = min(tem_recover,255);

Psnr = PSNR(Xfull,tem_recover,ones(size(mask))-mask); 

Xrecover=max(Xrecover,0);
Xrecover = min(Xrecover,255);

ret.Psnr = Psnr;
ret.Xrecover = Xrecover;
end