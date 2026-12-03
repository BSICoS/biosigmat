function addWaveletInputs(parser, name)
% ADDWAVELETINPUTS Register the ECG and sampling frequency for WaveDet.
%
%   ADDWAVELETINPUTS(PARSER, NAME) adds the required finite real ECG vector
%   and positive sampling frequency to the calling function's inputParser.

parser.FunctionName = name;
addRequired(parser, 'ecg', @(x) isnumeric(x) && isreal(x) && isvector(x) && ...
    ~isempty(x) && all(isfinite(x(:))));
addRequired(parser, 'fs', @(x) isnumeric(x) && isreal(x) && isscalar(x) && ...
    isfinite(x) && x > 0);
end
