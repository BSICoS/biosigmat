function sample = adjacentExtremum(direction, sig, reference)
% ADJACENTEXTREMUM Locate the nearest local extremum before or after a sample.
%
%   SAMPLE = ADJACENTEXTREMUM('before', SIG, REFERENCE) searches back from
%   the last sample of SIG. 'after' searches forward from the first. Both
%   return the first change of slope in recording coordinates, or empty
%   when there is no interior extremum. A zero slope also qualifies.

if strcmp(direction, 'before')
    sig = flipud(sig);
    step = -1;
else
    step = 1;
end
slope = diff(sig);
offset = find(slope(1:end-1) .* slope(2:end) <= 0, 1);
sample = reference + step * offset;
end
