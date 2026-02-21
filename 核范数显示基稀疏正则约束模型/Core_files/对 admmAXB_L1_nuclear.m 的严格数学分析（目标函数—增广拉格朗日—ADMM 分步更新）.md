# 对 `admmAXB_L1_nuclear.m` 的严格数学分析（目标函数—增广拉格朗日—ADMM 分步更新）

下面对 `admmAXB_L1_nuclear.m` 做**严格的目标函数—增广拉格朗日—ADMM 分步更新**分析，并把代码中的每一步与数学更新一一对应起来（含脚本里 `known` 掩码的约定）。

---

## 1. 变量与算子定义（对应代码）

- 观测矩阵（带缺失）：$M\in\mathbb{R}^{m\times n}$

- 掩码：$\Omega\in\{0,1\}^{m\times n}$  
  代码中 `known` 即 $\Omega$，其中 $\Omega_{ij}=1$ 表示该像素**已观测**，$\Omega_{ij}=0$ 表示**缺失**。

- 投影算子（只保留观测位置）：
  $$
  \mathcal{P}_\Omega(X)=\Omega\odot X
  $$
  以及补集投影：
  $$
  \mathcal{P}_{\Omega^c}(X)=(\mathbf{1}-\Omega)\odot X
  $$

- 正交 DCT 基：$B_1\in\mathbb{R}^{m\times m},\ B_2\in\mathbb{R}^{n\times n}$  
  由 `dct_orthobasis` 构造，满足正交性：
  $$
  B_1^\top B_1=I,\qquad B_2^\top B_2=I
  $$

- 变换域表示（双边正交变换）：
  $$
  \mathcal{T}(X)=B_1^\top X B_2,\qquad \mathcal{T}^{-1}(W)=B_1 W B_2^\top
  $$
  代码里：
  - `TX = B1' * X * B2` 对应 $\mathcal{T}(X)$  
  - `Tinv = B1 * (...) * B2'` 对应 $\mathcal{T}^{-1}(\cdot)$

---

## 2. 该求解器对应的目标函数（原始问题）

由注释与代码结构可知，它求解的是（矩阵补全 + 低秩 + 变换域稀疏）模型：

$$
\min_{X,W}\ \|X\|_*+\lambda\|W\|_1
\quad\text{s.t.}\quad
\mathcal{T}(X)=W,\ \ \mathcal{P}_\Omega(X)=\mathcal{P}_\Omega(M).
$$

等价地（用 $X=\mathcal{T}^{-1}(W)$ 表示由双 DCT 显示基生成）：

$$
\min_{X,W}\ \|X\|_*+\lambda\|W\|_1
\quad\text{s.t.}\quad
X=\mathcal{T}^{-1}(W),\ \ \mathcal{P}_\Omega(X)=\mathcal{P}_\Omega(M).
$$

> 解释：  
> - $\|X\|_*$（核范数）诱导 $X$ 低秩；  
> - $\|W\|_1$ 诱导 $W$ 在 DCT$\times$DCT 变换域稀疏；  
> - $\mathcal{P}_\Omega(X)=\mathcal{P}_\Omega(M)$ 保证观测像素严格一致（代码用“回填观测区域”实现硬约束）。

---

## 3. 增广拉格朗日（ADMM 形式）

将耦合约束写成
$$
W-\mathcal{T}(X)=0,
$$
引入对偶变量 $Z$（代码里 `Z`），惩罚参数 $\rho$（代码里输入 `rho`，外层常记为 `beta`），得到增广拉格朗日：

$$
\mathcal{L}_\rho(X,W,Z)
=
\|X\|_*+\lambda\|W\|_1
+\langle Z,\ W-\mathcal{T}(X)\rangle
+\frac{\rho}{2}\|W-\mathcal{T}(X)\|_F^2.
$$

并且始终保持可行集约束：
$$
\mathcal{P}_\Omega(X)=\mathcal{P}_\Omega(M),
$$
代码采用“先更新 $X$，再投影回观测集合（回填）”的方式实现。

---

## 4. ADMM 分步求解（逐步推导 + 对应代码）

ADMM 迭代包括 $X$-update、$W$-update 与对偶更新 $Z$-update。

### 4.1 $X$-subproblem（核范数近端：奇异值软阈值 SVT）

第 $k$ 次迭代中，固定 $W^k,Z^k$，更新 $X$：

$$
X^{k+1}
=
\arg\min_X\ \|X\|_*
+\frac{\rho}{2}\left\|W^k-\mathcal{T}(X)+\frac{Z^k}{\rho}\right\|_F^2
\quad\text{s.t.}\quad
\mathcal{P}_\Omega(X)=\mathcal{P}_\Omega(M).
$$

由于 $\mathcal{T}$ 是正交变换（DCT 正交基保证），有等距性质：
$$
\|W-\mathcal{T}(X)\|_F=\|\mathcal{T}^{-1}(W)-X\|_F.
$$

因此在**不考虑观测约束**时，上式等价为核范数的近端问题，其闭式解为奇异值软阈值（SVT）：
$$
X^{k+1}
=
\operatorname{SVT}_{1/\rho}\!\left(
\mathcal{T}^{-1}\!\left(W^k+\frac{Z^k}{\rho}\right)
\right),
$$
其中
$$
\operatorname{SVT}_{\tau}(Y)
=
U\,\operatorname{diag}((\sigma_i-\tau)_+)\,V^\top,
\quad
Y=U\,\operatorname{diag}(\sigma_i)\,V^\top.
$$

然后施加观测一致性（投影回约束集合）：
$$
X^{k+1}\leftarrow
\mathcal{P}_{\Omega^c}(X^{k+1})+\mathcal{P}_\Omega(M).
$$

**代码对应：**

1) 构造图像域“近端中心”：
```matlab
Tinv = B1 * (W + Z/rho) * B2';
```

对应

$$
Y=\mathcal{T}^{-1}\left(W^k+\frac{Z^k}{\rho}\right).
$$

SVD + 奇异值软阈值（SVT）：

```matlab
[U, S, V] = svd(Tinv, 'econ');
S = diag(S);
S = max(S - 1/rho, 0);
X = U * diag(S) * V';
```

对应

$$
X^{k+1}=\operatorname{SVT}_{1/\rho}(Y).
$$

回填观测像素（投影）：

```matlab
X = X .* ~known + M .* known;
```

对应

$$
X\leftarrow \mathcal{P}_{\Omega^c}(X)+\mathcal{P}_{\Omega}(M).
$$

备注：代码中 `tem = 0.5 * (Tinv);` 未被使用，为冗余语句，对算法无影响。

4.2 $W$-subproblem（$\ell_1$ 近端：逐元素软阈值）

固定 $X^{k+1},Z^k$，更新 $W$：

$$
W^{k+1}
=
\arg\min_W\ 
\lambda\|W\|_1
+
\frac{\rho}{2}
\left\|
W-\mathcal{T}(X^{k+1})+\frac{Z^k}{\rho}
\right\|_F^2.
$$

这是标准 $\ell_1$ 近端算子（soft-threshold），闭式解为：

$$
W^{k+1}
=
\mathcal{S}_{\lambda/\rho}
\left(
\mathcal{T}(X^{k+1})-\frac{Z^k}{\rho}
\right).
$$

其中逐元素软阈值定义为：

$$
\mathcal{S}_\tau(a)=\operatorname{sign}(a)\max(|a|-\tau,0).
$$

代码对应：

计算变换域系数：

```matlab
TX = B1' * X * B2;
```

对应 $\mathcal{T}(X^{k+1})$。

逐元素 soft-threshold：

```matlab
temp = TX - Z/rho;
W = sign(temp) .* max(abs(temp) - lambda/rho, 0);
```

对应

$$
W^{k+1}
=
\mathcal{S}_{\lambda/\rho}
\left(
\mathcal{T}(X^{k+1})-\frac{Z^k}{\rho}
\right).
$$

4.3 对偶变量更新（Dual ascent）

对偶更新为：

$$
Z^{k+1}=Z^k+\rho\left(W^{k+1}-\mathcal{T}(X^{k+1})\right).
$$

代码对应：

```matlab
Z = Z + rho * (W - TX);
```

5. 收敛判据（代码的停止条件）

代码使用“主变量相对变化”准则：

$$
\frac{\|X^k-X^{k-1}\|_F}{\|M\|_F}<\varepsilon,
$$

其中 $\varepsilon=10^{-4}$，且从 $k>10$ 才开始判断。

代码对应：

```matlab
if k > 10 && norm(X - lastX, 'fro') / norm(M, 'fro') < eeppss
    break;
end
```

6. 小结：该求解器每一步在解什么

将变换域变量回到图像域作为近端中心：

$$
Y=\mathcal{T}^{-1}\left(W+\frac{Z}{\rho}\right).
$$

对 $Y$ 做核范数近端（SVT）得到低秩 $X$：

$$
X=\operatorname{SVT}_{1/\rho}(Y).
$$

强制观测像素一致（回填投影）：

$$
X_\Omega=M_\Omega.
$$

将 $X$ 变回 DCT$\times$DCT 域并做 $\ell_1$ 近端得到稀疏 $W$：

$$
W=\mathcal{S}_{\lambda/\rho}\left(\mathcal{T}(X)-\frac{Z}{\rho}\right).
$$

更新对偶变量以逼近一致性约束 $W=\mathcal{T}(X)$：

$$
Z\leftarrow Z+\rho\left(W-\mathcal{T}(X)\right).
$$