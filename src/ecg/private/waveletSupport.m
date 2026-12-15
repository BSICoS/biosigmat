function [support, coefficients] = waveletSupport(bank, block, coefficients)
% WAVELETSUPPORT Fully supported samples on each wavelet scale.
%
%   SUPPORT = WAVELETSUPPORT(BANK, BLOCK) returns the first and last
%   recording samples (rows) with full filter support at each scale (columns).
%   [SUPPORT, COEFFICIENTS] = WAVELETSUPPORT(BANK, BLOCK, COEFFICIENTS)
%   marks padding as NaN in the copy used to locate peaks and crossings.

if isfield(bank, 'coefficients') && ~isempty(bank.coefficients)
    lengths = cellfun(@numel, bank.coefficients(:).');
    delays = bank.delays(:).';
elseif isfield(bank, 'l') && ~isempty(bank.l)
    % Cached spline wavelets store the scale lengths and delays directly.
    lengths = bank.l(:).';
    delays = bank.d(:).';
else
    % Older caches store FIR taps or two cascaded FIR stages per scale.
    if isfield(bank, 'scaleFilters')
        filters = bank.scaleFilters;
    else
        filters = bank.q_filters;
    end
    if iscell(filters)
        lengths = cellfun(@numel, filters(:).');
    else
        lengths = arrayfun(@(f) numel(f.Stage(1).Numerator) + ...
            numel(f.Stage(2).Numerator) - 1, filters);
        lengths = lengths(:).';
    end
    delays = floor((lengths - 1) / 2);
end
first = max(block.first, block.start + lengths - 1 - delays);
last = min(block.last, block.stop - delays);
support = [first; last];
if nargout > 1
    for scale = 1:numel(first)
        coefficients(1:first(scale)-block.first, scale) = NaN;
        coefficients(last(scale)-block.first+2:end, scale) = NaN;
    end
end
end
