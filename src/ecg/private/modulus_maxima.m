function indexes = modulus_maxima(x, first_samp, threshold, signo)
% MODULUS_MAXIMA Local maxima of |x| above a threshold (legacy modmax).
%
%   INDEXES = MODULUS_MAXIMA(X, FIRST_SAMP, THRESHOLD, SIGNO) returns the
%   indexes k >= FIRST_SAMP (FIRST_SAMP >= 2) where |X(k)| is a local
%   maximum (|X(k)| >= |X(k-1)| and |X(k)| > |X(k+1)|) and |X(k)| >=
%   THRESHOLD. SIGNO = +1 / -1 keeps only positive / negative values of X;
%   SIGNO = 0 keeps both.

indexes = [];
if length(x)<=1,
   return;
end

s = sign(x);
x = abs(x);

localmax =(x(first_samp:length(x)-1)>=x((first_samp-1):length(x)-2))...
&(x(first_samp:length(x)-1)>x((first_samp+1):length(x))...
&x(first_samp:length(x)-1)>=threshold)...
& s(first_samp:length(x)-1)*signo >=0;   % signo 0: any sign

indexes = find(localmax)+first_samp-1;
end
