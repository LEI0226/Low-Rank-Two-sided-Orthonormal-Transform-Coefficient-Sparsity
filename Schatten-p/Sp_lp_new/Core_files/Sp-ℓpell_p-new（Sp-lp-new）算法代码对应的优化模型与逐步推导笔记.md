# Sp-$\ell_p$-new（Sp-lp-new）算法代码对应的优化模型与逐步推导笔记

## 1. 变量、观测与算子定义

- 观测矩阵（采样图像）$Y\in\mathbb{R}^{m\times n}$：代码 `mask_image`
- 采样掩码 $\Omega\in\{0,1\}^{m\times n}$：代码 `mask`，$\Omega_{ij}=1$ 表示观测
- 观测集合 $\mathcal{I}=\{(i,j)\mid \Omega_{ij}=1\}$，缺失集合 $\mathcal{I}^c=\{(i,j)\mid \Omega_{ij}\neq 1\}$  
  代码：`idx=find(mask==1)`，`idx1=find(mask~=1)`
- 投影算子 $P_\Omega(\cdot)$：在 $\mathcal{I}$ 上保留条目，在 $\mathcal{I}^c$ 上置零

优化变量（与代码一致）：

- $X$：待恢复矩阵
- $E$：观测位置上的鲁棒误差项（仅在 $\mathcal{I}$ 更新）
- $Z$：低秩代理变量（用于施加 Schatten-$p$ 正则）
- $\Lambda,\Sigma$：拉格朗日乘子（代码 `Lamda`, `Sigma`）
- $\mu>0$：罚参数（代码 `miu`），$\rho\in(1,2)$ 用于递增（代码 `rho=1.2`）

---

## 2. 代码实现对应的求解目标函数（分裂约束形式）

与 2015 KIS 论文“Joint Schatten $p$-norm and $\ell_p$-norm robust matrix completion ...”一致，这段实现的关键点是**Schatten 项与 $\ell_p$ 项使用不同指数**：

- $p_1$：用于 $\ell_{p_1}$（误差/稀疏项）
- $p_2$：用于 Schatten-$p_2$（低秩项）

从代码中两处调用可直接读出：

- 更新 $E$：`solve_subproblem_11(..., p1)`  $\Rightarrow$ 误差项指数为 $p_1$
- 更新奇异值（即 $Z$）：`solve_subproblem_12(..., p2)` $\Rightarrow$ Schatten 项指数为 $p_2$

因此其对应的优化模型可写为：

$$
\begin{aligned}
\min_{X,E,Z}\quad & \|P_\Omega(E)\|_{p_1}^{p_1} + \gamma\,\|Z\|_{S_{p_2}}^{p_2} \\
\text{s.t.}\quad & P_\Omega(X - Y - E)=0, \\
& X - Z = 0.
\end{aligned}
$$

其中

- $\|P_\Omega(E)\|_{p_1}^{p_1}=\sum_{(i,j)\in\mathcal{I}} |E_{ij}|^{p_1}$
- $\|Z\|_{S_{p_2}}^{p_2}=\sum_k \sigma_k(Z)^{p_2}$

约束 $P_\Omega(X-Y-E)=0$ 等价于在观测位置满足 $X_{ij}=Y_{ij}+E_{ij}$，在缺失位置不强制。

---

## 3. 增广拉格朗日函数（与代码中的 $\Lambda,\Sigma,\mu$ 对应）

增广拉格朗日可写为：

$$
\begin{aligned}
\mathcal{L}_\mu(X,E,Z,\Lambda,\Sigma)
=&\ \|P_\Omega(E)\|_{p_1}^{p_1} + \gamma\|Z\|_{S_{p_2}}^{p_2} \\
&+ \langle \Lambda,\,P_\Omega(Y+E-X)\rangle + \frac{\mu}{2}\|P_\Omega(Y+E-X)\|_F^2 \\
&+ \langle \Sigma,\,X-Z\rangle + \frac{\mu}{2}\|X-Z\|_F^2.
\end{aligned}
$$

实现层面：

- $P_\Omega$ 没有显式出现，而是通过
  1) $X$ 在 `idx/idx1` 上分开闭式更新；
  2) $E$ 只在 `idx` 上更新（其余处等价固定为 0），
     来达到等价效果。

---

## 4. 逐步推导：每一次迭代的三个子问题

### 4.1 $X$-子问题（对应代码 “Update X”）

固定 $E^k,Z^k,\Lambda^k,\Sigma^k$，求：

$$
X^{k+1}=\arg\min_X\ 
\frac{\mu}{2}\|P_\Omega(X-(Y+E^k+\Lambda^k/\mu))\|_F^2
+\frac{\mu}{2}\|X-(Z^k-\Sigma^k/\mu)\|_F^2.
$$

定义两个临时量（与代码一致）：
$$
N := Z^k-\Sigma^k/\mu,\qquad
M := Y+E^k+\Lambda^k/\mu.
$$

元素级别分解：

- 若 $(i,j)\in\mathcal{I}$：

$$
\min_x\ \frac{\mu}{2}(x-M_{ij})^2+\frac{\mu}{2}(x-N_{ij})^2
\Rightarrow
x=\frac{M_{ij}+N_{ij}}{2}.
$$

- 若 $(i,j)\in\mathcal{I}^c$：

$$
\min_x\ \frac{\mu}{2}(x-N_{ij})^2 \Rightarrow x=N_{ij}.
$$

因此

$$
X^{k+1}_{ij}=
\begin{cases}
\frac{M_{ij}+N_{ij}}{2}, & (i,j)\in\mathcal{I},\\
N_{ij}, & (i,j)\in\mathcal{I}^c.
\end{cases}
$$

代码对应：

- `N = Z-Sigma/miu; M = E+mask_image+Lamda/miu;`
- `X(idx) = (N(idx)+M(idx))/2; X(idx1) = N(idx1);`

停止准则（代码 `TOLL`）：
$$
\mathrm{TOLL}=\frac{\|X^{k+1}-X^k\|_F}{\max(\|X^{k+1}\|_F,1)}.
$$

---

### 4.2 $E$-子问题（对应代码 “Update E” + `solve_subproblem_11`）

固定 $X^{k+1}$，求：

$$
E^{k+1}=\arg\min_E\ \|P_\Omega(E)\|_{p_1}^{p_1}
+\frac{\mu}{2}\|P_\Omega(E-(X^{k+1}-Y-\Lambda^k/\mu))\|_F^2.
$$

令
$$
H := X^{k+1}-Y-\Lambda^k/\mu
$$
代码：`H = X-mask_image-Lamda/miu;`

对观测位置 $(i,j)\in\mathcal{I}$，逐元素问题为（设 $\alpha=H_{ij}$）：

$$
E^{k+1}_{ij}=\arg\min_e\ |e|^{p_1}+\frac{\mu}{2}(e-\alpha)^2.
$$

同乘 $2/\mu$（不改变最优解）得：

$$
E^{k+1}_{ij}=\arg\min_e\ (e-\alpha)^2+\lambda|e|^{p_1},
\qquad \lambda=\frac{2}{\mu}.
$$

这就是代码中子问题 (11)：

- `E(idx(j)) = solve_subproblem_11(H(idx(j)), 2/miu, p1);`

#### 子问题 (11) 的驻点条件（解释函数形式）

目标：
$$
\min_x\ (x-\alpha)^2+\lambda|x|^{p_1}.
$$

若 $x\neq 0$，一阶条件：
$$
2(x-\alpha)+\lambda p_1\,\mathrm{sign}(x)\,|x|^{p_1-1}=0.
$$

当 $p_1\in(0,1)$ 时非凸，可能出现多个局部极小点；代码策略为：

- 在正半轴、负半轴分别用牛顿迭代求驻点候选；
- 将 $0$ 与两个驻点候选比较目标值，取最小者作为全局候选（在该 1D 情形下是常见做法）。

---

### 4.3 $Z$-子问题（对应代码 “Update Z” + `solve_subproblem_12`）

固定 $X^{k+1}$，求：

$$
Z^{k+1}=\arg\min_Z\ \gamma\|Z\|_{S_{p_2}}^{p_2}+\frac{\mu}{2}\|Z-(X^{k+1}+\Sigma^k/\mu)\|_F^2.
$$

令
$$
G := X^{k+1}+\Sigma^k/\mu
$$
代码：`G = X + Sigma/miu;`

对 $G$ 做 SVD：
$$
G=U\,\mathrm{diag}(s)\,V^\top,\quad s=\{s_j\}.
$$

利用 Schatten-$p$ 只作用于奇异值，并且 Frobenius 二次项在正交变换下不变，则 $Z$-子问题可化为对每个奇异值的独立近端问题：

$$
\sigma_j^{k+1}
=\arg\min_{\sigma\ge 0}\ (\sigma-s_j)^2+\lambda\,\sigma^{p_2},
\qquad \lambda=\frac{2\gamma}{\mu}.
$$

然后
$$
Z^{k+1}=U\,\mathrm{diag}(\sigma^{k+1})\,V^\top.
$$

代码对应：

- `[U,S,V] = svd(G,0); s = diag(S);`
- `s(j) = solve_subproblem_12(s(j), 2*gamma/miu, p2);`
- `Z = U*diag(s)*V';`

#### 子问题 (12) 的驻点条件（解释函数形式）

目标：
$$
\min_{\sigma\ge 0}\ (\sigma-\alpha)^2+\lambda\sigma^{p_2}.
$$

若 $\sigma>0$，一阶条件：
$$
2(\sigma-\alpha)+\lambda p_2\,\sigma^{p_2-1}=0.
$$

代码用与 (11) 类似的临界量
$$
a=\Big(\frac{\lambda p_2(1-p_2)}{2}\Big)^{\frac{1}{2-p_2}}+\varepsilon
$$
来判断是否存在非零极小点，并在存在时用牛顿迭代求驻点；最后将该点与 $\sigma=0$ 竞争（若目标值不优于 0，则置 0），从而实现“非凸奇异值阈值化”。

---

## 5. 乘子更新与罚参数更新（与代码一致）

对约束 $P_\Omega(Y+E-X)=0$：
$$
\Lambda^{k+1}=\Lambda^k+\mu\,(Y+E^{k+1}-X^{k+1}).
$$
代码：

- `Lamda = Lamda + miu*(E - X + mask_image);`

对约束 $X-Z=0$：
$$
\Sigma^{k+1}=\Sigma^k+\mu\,(X^{k+1}-Z^{k+1}).
$$
代码：

- `Sigma = Sigma + miu*(X-Z);`

罚参数递增：
$$
\mu\leftarrow\rho\mu,\quad 1<\rho<2,
$$
代码：

- `miu = miu*rho;`

---

## 6. 汇总：数学版迭代流程（与代码逐行对齐）

初始化：
$$
X^0=P_\Omega(Y),\ E^0=0,\ Z^0=0,\ \Lambda^0=0,\ \Sigma^0=0,\ \mu=\mu_0.
$$

对 $k=0,1,2,\dots$：

1) $X$ 更新：令 $N=Z^k-\Sigma^k/\mu,\ M=Y+E^k+\Lambda^k/\mu$

$$
X^{k+1}_{ij}=
\begin{cases}
\frac{M_{ij}+N_{ij}}{2}, & (i,j)\in\mathcal{I},\\
N_{ij}, & (i,j)\in\mathcal{I}^c.
\end{cases}
$$

2) $E$ 更新（观测位置逐元素）：

$$
E^{k+1}_{ij}=
\arg\min_e\ (e-H_{ij})^2+\frac{2}{\mu}|e|^{p_1},
\quad H=X^{k+1}-Y-\Lambda^k/\mu,\ (i,j)\in\mathcal{I}.
$$

3) $Z$ 更新（SVD + 奇异值逐元素）：

$$
G=X^{k+1}+\Sigma^k/\mu=U\mathrm{diag}(s)V^\top,
$$

$$
\sigma_j^{k+1}=\arg\min_{\sigma\ge 0}\ (\sigma-s_j)^2+\frac{2\gamma}{\mu}\sigma^{p_2},
\qquad
Z^{k+1}=U\mathrm{diag}(\sigma^{k+1})V^\top.
$$

4) 乘子更新：

$$
\Lambda^{k+1}=\Lambda^k+\mu(Y+E^{k+1}-X^{k+1}),\qquad
\Sigma^{k+1}=\Sigma^k+\mu(X^{k+1}-Z^{k+1}).
$$

5) 罚参数：

$$
\mu\leftarrow\rho\mu.
$$

6) 停止：

$$
\frac{\|X^{k+1}-X^k\|_F}{\max(\|X^{k+1}\|_F,1)}\le \mathrm{tol}.
$$

---

## 7. 与 Sp-lp（2012 版本）相比的“本质差异一句话”

- Sp-lp（2012）：通常同一个 $p$ 同时用于 $\ell_p$（误差）与 Schatten-$p$（低秩）。
- Sp-lp-new（2015）：允许 **两者指数分离**，即用 $p_1$ 控制误差稀疏/鲁棒性，用 $p_2$ 控制低秩强度与非凸程度；代码正是通过
  - $E$ 用 $p_1$
  - 奇异值（$Z$）用 $p_2$
    来实现该分离建模。