% --------------------- A Demo for Matrix Completion  ---------------------
% 
% A simple demo for matrix completion, including the following methods:
%
% -- SVP
% -- SVT
% -- Sp-lp
% -- Sp-lp-new
% -- TNNR 
%
% ✅ 新增：对每个方法在【缺失区域】上计算 PSNR / SSIM
%    依赖同目录下：
%      - PSNR.m              （你给的 masked PSNR）
%      - SSIM_masked_gray.m  （你给的 masked SSIM）
%
% Author: Hao Liang 
% Last modified by: 22/03/11
%

%% Experiment setup
clc; clear; close all;

% Load figure
image = imread('house.png'); image = image(:,:,1); img = double(image);

% Normalization (0..1)
xm = min(img(:)); Io = img - xm; img = Io/max(Io(:)); 

% Parameters setting
[nx,ny,~] = size(image);
tol = 1e-4;      % stopping criteria
maxIter = 1000;  % maximum allowable iterations

% Random mask
mask = zeros(nx,ny); samp_rate = 0.4;  % sampling rate 
chosen = randperm(nx*ny,round(samp_rate*nx*ny)); mask(chosen) = 1 ;

% Masked image
mask_image = img.*mask; 

% ✅ 缺失区域掩码（你的指标函数约定：missing=1 表示要评估的缺失区）
missing = 1 - mask;

% ✅ 将 0..1 的归一化图映射回 0..255 再做指标（与你的 PSNR/SSIM 函数一致）
Xfull_255       = img * 255;
mask_image_255  = mask_image * 255;

%% SVP
step = 1/samp_rate/sqrt(maxIter); k = 10;
SVP_recon = SVP(mask_image,mask,step,k,maxIter,tol);

%% SVT
tao = sqrt(nx*ny); step = 1.2*samp_rate; 
SVT_recon = SVT(mask_image,mask,tao,step,maxIter,tol);

%% Sp-lp
gamma = 1; p = 0.1;
Sp_lp_recon = Sp_lp(mask_image,mask,gamma,p,maxIter,tol);

%% TNNR-ADMM
beta = 1; rank_r = 1;
TNNR_recon = TNNR_ADMM(mask_image,mask,beta,rank_r,maxIter,tol);

%% Sp-lp-new
gamma = 1; p1 = 0.1; p2 = 0.2;
Sp_lp_new_recon = Sp_lp_new(mask_image,mask,gamma,p1,p2,maxIter,tol);

%% ✅ Metrics on missing region (PSNR / SSIM) for each method
% 说明：各算法输出通常仍在 0..1（与输入 img 一致），这里统一映射到 0..255 再算指标
SVP_255       = SVP_recon       * 255;
SVT_255       = SVT_recon       * 255;
Sp_lp_255     = Sp_lp_recon     * 255;
TNNR_255      = TNNR_recon      * 255;
Sp_lp_new_255 = Sp_lp_new_recon * 255;

% PSNR（缺失区）
PSNR_SVP       = PSNR(Xfull_255, SVP_255,       missing);
PSNR_SVT       = PSNR(Xfull_255, SVT_255,       missing);
PSNR_Sp_lp     = PSNR(Xfull_255, Sp_lp_255,     missing);
PSNR_TNNR      = PSNR(Xfull_255, TNNR_255,      missing);
PSNR_Sp_lp_new = PSNR(Xfull_255, Sp_lp_new_255, missing);

% SSIM（缺失区）
SSIM_SVP       = SSIM_masked_gray(Xfull_255, SVP_255,       missing);
SSIM_SVT       = SSIM_masked_gray(Xfull_255, SVT_255,       missing);
SSIM_Sp_lp     = SSIM_masked_gray(Xfull_255, Sp_lp_255,     missing);
SSIM_TNNR      = SSIM_masked_gray(Xfull_255, TNNR_255,      missing);
SSIM_Sp_lp_new = SSIM_masked_gray(Xfull_255, Sp_lp_new_255, missing);

% 打印汇总
fprintf('\n=========== Metrics on Missing Region (missing=1) ===========\n');
fprintf('Sampling rate = %.2f (missing rate = %.2f)\n', samp_rate, 1-samp_rate);
fprintf('SVP       : PSNR = %.4f dB | SSIM = %.6f\n', PSNR_SVP,       SSIM_SVP);
fprintf('SVT       : PSNR = %.4f dB | SSIM = %.6f\n', PSNR_SVT,       SSIM_SVT);
fprintf('Sp-lp     : PSNR = %.4f dB | SSIM = %.6f\n', PSNR_Sp_lp,     SSIM_Sp_lp);
fprintf('TNNR-ADMM : PSNR = %.4f dB | SSIM = %.6f\n', PSNR_TNNR,      SSIM_TNNR);
fprintf('Sp-lp-new : PSNR = %.4f dB | SSIM = %.6f\n', PSNR_Sp_lp_new, SSIM_Sp_lp_new);
fprintf('=============================================================\n\n');

%% Experimental results (visualization)
figure; imshow(image,[]); title('Original image','FontSize',15,'FontName','Times New Roman'); 
figure; imshow(mask_image,[]); title(['Masked image (sampling rate = ', num2str(samp_rate),')'],'FontSize',15,'FontName','Times New Roman'); 

figure; imshow(SVP_recon,[]); title(sprintf('SVP | PSNR(miss)=%.2f | SSIM(miss)=%.4f', PSNR_SVP, SSIM_SVP), ...
    'FontSize',15,'FontName','Times New Roman');

figure; imshow(SVT_recon,[]); title(sprintf('SVT | PSNR(miss)=%.2f | SSIM(miss)=%.4f', PSNR_SVT, SSIM_SVT), ...
    'FontSize',15,'FontName','Times New Roman');

figure; imshow(Sp_lp_recon,[]); title(sprintf('Sp-lp | PSNR(miss)=%.2f | SSIM(miss)=%.4f', PSNR_Sp_lp, SSIM_Sp_lp), ...
    'FontSize',15,'FontName','Times New Roman');

figure; imshow(TNNR_recon,[]); title(sprintf('TNNR-ADMM | PSNR(miss)=%.2f | SSIM(miss)=%.4f', PSNR_TNNR, SSIM_TNNR), ...
    'FontSize',15,'FontName','Times New Roman');

figure; imshow(Sp_lp_new_recon,[]); title(sprintf('Sp-lp-new | PSNR(miss)=%.2f | SSIM(miss)=%.4f', PSNR_Sp_lp_new, SSIM_Sp_lp_new), ...
    'FontSize',15,'FontName','Times New Roman');
