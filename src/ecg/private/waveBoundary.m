function boundary = waveBoundary(side, peak, sig, factor)
% WAVEBOUNDARY Locate the onset or offset from an outer wavelet slope.
%
%   BOUNDARY = WAVEBOUNDARY('onset', PEAK, SIG, FACTOR) searches back from
%   the peak at the end of SIG. 'offset' searches forward from the peak
%   at its start. Return the first threshold or local-minimum boundary,
%   or the far end of the segment when neither criterion is met.

if isempty(peak) || isempty(sig)
    boundary = [];
    return;
end
if strcmp(side, 'onset')
    sig = flipud(sig);
    step = -1;
else
    step = 1;
end

tail = abs(sig(2:end));
thresholdOffset = find(tail < abs(sig(1)) / factor, 1);
% The minimum criterion uses the offset immediately before the minimum.
minimumOffset = find(tail(2:end-1) <= tail(1:end-2) & ...
    tail(2:end-1) <= tail(3:end), 1);
offset = min([numel(tail); thresholdOffset(:); minimumOffset(:)]);
boundary = peak + step * offset;
end
