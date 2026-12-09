function addWaveletInputs(parser, name, fs)
% ADDWAVELETINPUTS Register the ECG and sampling frequency for WaveDet.
%
%   ADDWAVELETINPUTS(PARSER, NAME, FS) registers the ECG, sampling frequency
%   and optional filter bank for that sampling frequency.

parser.FunctionName = name;
addRequired(parser, 'ecg', @(x) isnumeric(x) && isreal(x) && isvector(x) && ...
    ~isempty(x) && all(isfinite(x(:))));
addRequired(parser, 'fs', @(x) isnumeric(x) && isreal(x) && isscalar(x) && ...
    isfinite(x) && x > 0);
addParameter(parser, 'FilterBank', [], @(bank) isMatchingBank(bank, fs));
end


%% ISMATCHINGBANK
function valid = isMatchingBank(bank, fs)
% ISMATCHINGBANK Check a filter bank supplied to a WaveDet function.
%
%   VALID = ISMATCHINGBANK(BANK, FS) accepts [] for internal preparation or
%   a bank returned by WAVEDETFILTERS for the supplied sampling frequency.

valid = isequal(bank, []) || (isstruct(bank) && isscalar(bank) && ...
    all(isfield(bank, {'fs', 'design', 'coefficients', 'lengths', 'delays', ...
    'scaleFilters', 'begoverlap', 'endoverlap'})) && isequal(bank.fs, double(fs)) && ...
    iscell(bank.coefficients) && numel(bank.coefficients) == 5 && ...
    numel(bank.delays) == 5 && numel(bank.lengths) == 5);
if ~valid
    error('wavedet:InvalidFilterBank', 'Supply a bank returned by wavedetfilters for this sampling frequency.');
end
end
