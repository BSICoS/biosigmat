function index = zero_crossing(x)
% ZERO_CROSSING First zero crossing of a vector (legacy zerocros).
%
%   INDEX = ZERO_CROSSING(X) returns the first k with X(k)*X(k+1) <= 0, or
%   k+1 if |X(k+1)| < |X(k)| (the sample closest to zero). Empty if X does
%   not cross zero.

m = x(2:end).*x(1:end-1);
index = min(find(m<=0)); %#ok<MXFND>
if abs(x(index))>abs(x(index+1)),
  index = index+1;
end
end
