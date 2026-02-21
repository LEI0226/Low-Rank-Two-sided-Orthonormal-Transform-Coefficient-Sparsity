function B = dct_orthobasis(N)
    B = zeros(N);
    alpha = [sqrt(1/N), repmat(sqrt(2/N),1,N-1)];
    for k = 0:N-1
        for n = 0:N-1
            B(n+1,k+1) = alpha(k+1)*cos(pi*(2*n+1)*k/(2*N));
        end
    end
end
