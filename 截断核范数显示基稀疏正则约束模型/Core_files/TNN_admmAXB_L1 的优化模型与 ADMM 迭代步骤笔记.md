# TNN_admmAXB_L1 的优化模型与 ADMM 迭代步骤笔记

## 1. 变量与约束（对应代码中的符号）

- 给定：观测矩阵 $M\in\mathbb{R}^{m\times n}$，观测掩码 $known\in\{0,1\}^{m\times n}$（$1$ 表示观测，$0$ 表示缺失）。
- 变换基：$B_1\in\mathbb{R}^{m\times m},\ B_2\in\mathbb{R}^{n\times n}$（正交 DCT 基）。
- 主变量：$X\in\mathbb{R}^{m\times n}$（待恢复矩阵）。
- 变换域稀疏变量：$W\in\mathbb{R}^{m\times n}$（对应 $B_1^T X B_2$ 的稀疏表示）。
- 额外分裂变量（代码中出现）：$N\in\mathbb{R}^{m\times n}$（用于承载观测一致性投影的分裂变量）。
- 对偶变量：$Y\in\mathbb{R}^{m\times n}$（约束 $X=N$ 的拉格朗日乘子），$Z\in\mathbb{R}^{m\times n}$（约束 $W=B_1^T X B_2$ 的拉格朗日乘子）。
- 参数：$\rho>0$（ADMM 惩罚系数），$\lambda>0$（$L_1$ 稀疏权重）。
- 截断核范数项相关：外层给定 $A,B$（用于线性项 $-\langle AB, N\rangle$ 的构造，其中代码中 $AB=A^TB$）。

---

## 2. 该程序在求解的目标函数（从代码结构还原）

该 ADMM 实现等价于在以下“低秩 + 变换域稀疏 + 观测一致性”框架下求解（其中包含截断核范数线性化产生的线性项）：

$$
\min_{X,N,W}\ \|X\|_* + \lambda\|W\|_1 - \langle AB, N\rangle
$$

$$
\text{s.t.}\quad 
\begin{cases}
X = N,\\
W = B_1^T X B_2,\\
P_\Omega(N)=P_\Omega(M).
\end{cases}
$$

其中：
- $\langle AB,N\rangle = \mathrm{trace}((AB)^T N)$；
- $P_\Omega(\cdot)$ 表示对观测集合 $\Omega=\{(i,j): known_{ij}=1\}$ 的投影算子：
$$
P_\Omega(N)=N\odot known,
$$
并通过约束 $P_\Omega(N)=P_\Omega(M)$ 保证观测像素严格一致。

> 注：你代码注释里写的是 “$X = B_1 W B_2'$”，但实际实现用的是  
> $TX=B_1^T X B_2$，并通过约束 $W=TX$ 来实现“显示基稀疏约束”。  
> 因此更一致的数学形式是 $W=B_1^T X B_2$。

---

## 3. 增广拉格朗日与 ADMM 分裂（对应代码的两条耦合约束）

引入约束：
- $X=N$（由 $Y$ 作为对偶变量）
- $W=B_1^T X B_2$（由 $Z$ 作为对偶变量）

增广拉格朗日可写为：

$$
\mathcal{L}_\rho(X,N,W,Y,Z)
= \|X\|_* + \lambda\|W\|_1 - \langle AB, N\rangle
+ \langle Y, X-N\rangle + \frac{\rho}{2}\|X-N\|_F^2
+ \langle Z, W - B_1^T X B_2\rangle + \frac{\rho}{2}\|W - B_1^T X B_2\|_F^2
$$

同时带有硬约束 $P_\Omega(N)=P_\Omega(M)$（代码通过投影实现）。

---

## 4. 每一步迭代对应的优化子问题（逐行对齐代码）

设第 $k$ 次迭代变量为 $(X^k,N^k,W^k,Y^k,Z^k)$。

### 4.1 X-update：核范数近端（SVT）步骤

代码构造：
$$
tem = \frac{1}{2}\Big(N^k - \frac{Y^k}{\rho} + B_1\big(W^k+\frac{Z^k}{\rho}\big)B_2^T\Big)
$$

然后做 SVD 并奇异值软阈值：
$$
tem = U\Sigma V^T,\qquad
X^{k+1} = U\,\max(\Sigma-\tau,0)\,V^T
$$

其中原代码阈值为：
$$
\tau = \frac{1}{2\rho}.
$$

解释：该步等价于解如下近端问题：
$$
X^{k+1}= \arg\min_X\ \|X\|_* + \frac{\rho}{2}\|X - tem\|_F^2,
$$
其闭式解即 SVT。

---

### 4.2 W-update：$L_1$ 软阈值（变换域稀疏）

代码对应：
$$
temp = B_1^T X^{k+1} B_2 - \frac{Z^k}{\rho}.
$$

数学上对应子问题：
$$
W^{k+1} = \arg\min_W\ \lambda\|W\|_1 + \frac{\rho}{2}\Big\|W - \Big(B_1^T X^{k+1} B_2 - \frac{Z^k}{\rho}\Big)\Big\|_F^2.
$$

标准逐元素 soft-threshold 闭式解为：
$$
W^{k+1} = \mathcal{S}_{\lambda/\rho}\Big(B_1^T X^{k+1} B_2 - \frac{Z^k}{\rho}\Big),
$$
其中
$$
\mathcal{S}_\theta(t)=\mathrm{sign}(t)\max(|t|-\theta,0).
$$

---

### 4.3 N-update：带线性项的二次最小化 + 观测投影（硬约束）

代码先做：
$$
N \leftarrow \frac{Y^k + AB + \rho X^{k+1}}{\rho}.
$$

再做观测区域投影（硬约束）：
$$
N^{k+1} = M\odot known + N\odot(1-known).
$$

数学含义：

先解二次子问题（忽略硬约束）：
$$
\tilde N = \arg\min_N\ -\langle AB,N\rangle + \frac{\rho}{2}\Big\|X^{k+1}-N+\frac{Y^k}{\rho}\Big\|_F^2,
$$
其一阶条件给出：
$$
\tilde N = X^{k+1} + \frac{Y^k}{\rho} + \frac{AB}{\rho},
$$
与代码完全一致（同一表达式重排）。

再对硬约束 $P_\Omega(N)=P_\Omega(M)$ 做投影：
$$
N^{k+1} = \Pi_{\{P_\Omega(N)=P_\Omega(M)\}}(\tilde N),
$$
即“观测位置替换为 $M$，缺失位置保留 $\tilde N$”。

---

### 4.4 对偶变量更新（Y-update 与 Z-update）

代码：
$$
Y^{k+1} = Y^k + \rho(X^{k+1}-N^{k+1}),
$$

$$
Z^{k+1} = Z^k + \rho\Big(W^{k+1}-B_1^T X^{k+1} B_2\Big).
$$

这就是对两条等式约束的标准 ADMM 对偶上升更新。

---

## 5. 停止准则（代码中的 break 条件）

代码中使用相对 Frobenius 误差阈值 $1\times 10^{-4}$，并在多处提前退出：

1) $X$ 变化小：
$$
\frac{\|X^{k+1}-X^k\|_F}{\|M\|_F} < 10^{-4}.
$$

2) $N$ 变化小：
$$
\frac{\|N^{k+1}-N^k\|_F}{\|M\|_F} < 10^{-4}.
$$

3) 原始残差（约束 $X=N$）小：
$$
\frac{\|X^{k+1}-N^{k+1}\|_F}{\|M\|_F} < 10^{-4}.
$$

---

## 6. 迭代流程总结（便于你写“算法框”）

对 $k=0,1,\dots$：

1) 构造近端中心并做 SVT：
$$
tem=\frac{1}{2}\Big(N^k-\frac{Y^k}{\rho}+B_1(W^k+\frac{Z^k}{\rho})B_2^T\Big),
\quad
X^{k+1}=\mathrm{SVT}_\tau(tem),
\quad \tau=\frac{1}{2\rho}.
$$

2) 变换域稀疏更新（soft-threshold）：
$$
W^{k+1}=\mathcal{S}_{\lambda/\rho}\Big(B_1^T X^{k+1}B_2 - \frac{Z^k}{\rho}\Big).
$$

3) 带线性项的二次步 + 观测投影：
$$
\tilde N = X^{k+1}+\frac{Y^k}{\rho}+\frac{AB}{\rho},
\quad
N^{k+1} = M\odot known + \tilde N\odot(1-known).
$$

4) 对偶更新：
$$
Y^{k+1}=Y^k+\rho(X^{k+1}-N^{k+1}),
\quad
Z^{k+1}=Z^k+\rho\Big(W^{k+1}-B_1^T X^{k+1}B_2\Big).
$$

满足停止阈值则终止。