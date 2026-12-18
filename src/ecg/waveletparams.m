function params = waveletparams(overrides)
% WAVELETPARAMS Get or customize ECG wavelet detection and delineation settings.
%
%   PARAMS = WAVELETPARAMS() returns the defaults used by WAVEDET and WAVEDEL.
%   All time settings are in seconds. The groups are:
%     detection    QRS slope linking, pruning and refractory period
%     searchback   recovery of missed beats
%     refinement   alignment of supplied beat times in WAVEDEL
%     qrs          QRS morphology and boundaries in both functions
%     p, t         P and T wave searches and boundaries in WAVEDEL
%
%   PARAMS = WAVELETPARAMS(OVERRIDES) fills omitted fields with defaults.
%   Supply a scalar struct with the same group and field names, including
%   case. Each call starts from the defaults. Invalid settings raise an error.
%   WAVEDET and WAVEDEL accept the same partial struct directly as 'Params'.
%
%   Example:
%     params = waveletparams();
%     params.detection.refractoryPeriod = 0.2;
%     params.t.detectionFraction = 0.3;
%     [~, qrs, w] = wavedet(ecg, fs, 'Params', params);
%     marks = wavedel(ecg, fs, qrs, w, 'Params', params);
%
%   See also WAVEDET, WAVEDEL, WAVELETBANK

% Initial QRS detection
params.detection.linkHalfWindow = 0.025;  % Search radius for linking same-sign slopes across scales.
params.detection.crossingWindow = 0.125;  % Maximum delay from the earlier slope to the scale-1 crossing.
params.detection.thresholds = [0.5 0.5 0.5 1];  % Initial RMS multipliers for scales 1 to 4.
params.detection.redundancyPeakRatio = 1.2;  % Dominance ratio for magnitude per sample of separation in both passes.
params.detection.maxLogThreshold = 5 + log(5);  % Upper bound on the scale-3 log-magnitude threshold.
params.detection.logMargin = 0.5;  % Margin below the mean log magnitude at scale 3.
params.detection.isolationWindow = 0.15;  % Separation used to reject isolated maxima lines.
params.detection.pairWindow = 0.12;  % Distance limit for pairing opposite slopes at the edges.
params.detection.redundancyWindowFactor = 1.5;  % Positive-line pruning radius in multiples of the pair window.
params.detection.adjacentPeakWindow = 0.1;  % Search radius for nearby scale-2 extrema.
params.detection.refractoryPeriod = 0.275;  % Minimum spacing for adjacent candidates before adaptation.
params.detection.refractoryReduction = 0;  % Multiply the period by this value repeatedly for fast rhythms. Zero disables adaptation.
params.detection.adaptationThreshold = 0.25;  % Only start shortening a refractory period above this value.
params.detection.fastRrRatio = 4/3;  % Count RR medians below this multiple of the refractory period as short.
params.detection.fastRrFraction = 0.6;  % Short RR fraction that must be exceeded for adaptation.

% Search for missed beats
params.searchback.thresholds = [0.25 0.25 0.25 0.25];  % Independent RMS multipliers for scales 1 to 4 when recovering missed beats.
params.searchback.peakRatio = 1.2;  % Required magnitude ratio to follow the strongest peak instead of the nearest.
params.searchback.logMargin = 0.5;  % Extra margin below the initial log threshold.
params.searchback.redundancyWindowFactor = 2;  % Positive-line pruning radius in multiples of the pair window.
params.searchback.minPreviousRr = 0.3;  % Minimum previous RR to enable the relative gap test.
params.searchback.rrRatio = 1.5;  % Relative gap limit in multiples of the preceding median RR.
params.searchback.maxRr = 1.5;  % Absolute RR limit for repeating detection.
params.searchback.minWindow = 0.1;  % Minimum usable gap after excluding refractory periods on both sides.
params.searchback.finalGapRatio = 2;  % Trailing gap limit in multiples of the median RR.

% Refine supplied QRS marks
params.refinement.halfWindow = 0.12;  % Radius around a supplied mark for finding the main scale-3 slope.
params.refinement.linkHalfWindow = 0.025;  % Radius for following slopes from scale 3 to scale 1.
params.refinement.crossingWindow = 0.125;  % Maximum slope spacing and delay to the refined scale-1 crossing.

% QRS morphology and boundaries
params.qrs.halfWindow = 0.1;  % Radius for the main slopes and scale-2 reference magnitude.
params.qrs.prePeakWindow = 0.07;  % Look before the leading slope for a same-sign notch.
params.qrs.postPeakWindow = 0.13;  % Look after the trailing slope for a same-sign notch.
params.qrs.preOppositeWindow = 0.07;  % Look before the leading slope for an opposite slope when signs match.
params.qrs.postOppositeWindow = 0.1;  % Look after the trailing slope for an opposite slope when signs match.
params.qrs.preCrossingWindow = 0.08;  % Search backwards from the leading slope for a crossing.
params.qrs.postCrossingWindow = 0.13;  % Search forwards from the trailing slope for a crossing.
params.qrs.preSlopeWindow = 0.08;  % Search backwards from a crossing for a supporting slope.
params.qrs.postSlopeWindow = 0.08;  % Search forwards from a crossing for a supporting slope.
params.qrs.preNotchWindow = 0.08;  % Search backwards for a notch on the preceding deflection.
params.qrs.postNotchWindow = 0.1;  % Search forwards for a notch on the following deflection.
params.qrs.secondPreCrossingWindow = 0.08;  % Search backwards from the preceding slope for another crossing.
params.qrs.secondPostCrossingWindow = 0.13;  % Search forwards from the following slope for another crossing.
params.qrs.maxPreDelay = 0.16;  % Maximum delay from an isolated preceding crossing to the main mark.
params.qrs.maxPostDelay = 0.16;  % Maximum delay from the main mark to an isolated following crossing.
params.qrs.maxPreSpacing = 0.16;  % Maximum spacing between preceding crossings.
params.qrs.maxPostSpacing = 0.16;  % Maximum spacing between following crossings.
params.qrs.notchFraction = 0.2;  % Same-sign notch threshold relative to the largest slope.
params.qrs.preFraction = 0.06;  % Relative threshold for the preceding deflection.
params.qrs.postFraction = 0.09;  % Relative threshold for the following deflection.
params.qrs.outerPreFraction = 0.15;  % Relative threshold for a second preceding deflection or notch.
params.qrs.outerPostFraction = 0.18;  % Relative threshold for a second following deflection or notch.
params.qrs.onsetWindow = 0.08;  % Search backwards from the first outer slope for onset.
params.qrs.offsetWindow = 0.08;  % Search forwards from the last outer slope for offset.
params.qrs.qOnsetFactor = 15;  % Slope divisor for Q onset.
params.qrs.rOnsetFactor = 20;  % Slope divisor for onset when R or S is first.
params.qrs.rOffsetFactor = 14;  % Slope divisor for R or R prime offset.
params.qrs.sOffsetFactor = 8;  % Slope divisor for S offset.
params.qrs.maxOnsetDelay = 0.12;  % Maximum onset lead relative to the main QRS mark.
params.qrs.maxQDelay = 0.05;  % Maximum delay from onset to Q.
params.qrs.maxRDelay = 0.08;  % Maximum delay from onset to R.
params.qrs.maxOffsetFromQrs = 0.12;  % Maximum delay from the main mark to offset when R prime is last.
params.qrs.maxOffsetFromRPrime = 0.12;  % Maximum delay from R prime to offset.
params.qrs.maxOffsetFromQrsForS = 0.27;  % Maximum delay from the main mark to offset when S is last.
params.qrs.maxOffsetFromS = 0.15;  % Maximum delay from S to offset.

% P-wave delineation
params.p.detectionFraction = 0.02;  % Both slopes must exceed this multiple of the P reference amplitude.
params.p.secondaryPeakFraction = 1/8;  % Minimum relative magnitude of an additional P slope.
params.p.windowLookback = 0.34;  % Maximum lookback before QRS onset.
params.p.marginBeforeQrs = 0.05;  % End margin before QRS onset and fallback onset lead.
params.p.minWindow = 0.1;  % Minimum usable P search duration.
params.p.maxPeakSeparation = 0.11;  % Upper limit on the spacing between opposite P slopes.
params.p.onsetFactor = 2;  % Slope divisor for P onset.
params.p.offsetFactor = 1.1;  % Slope divisor for P offset.
params.p.boundaryWindow = 0.1;  % Search span from each outer P slope.

% T-wave delineation
params.t.detectionFraction = 0.25;  % At least one slope must exceed this multiple of the T reference RMS.
params.t.secondaryPeakFraction = 1/8;  % Minimum relative magnitude of an additional T slope.
params.t.biphasicFactor = 2.5;  % Extra multiplier for the weaker slope in a biphasic T.
params.t.isolatedRr = 1;  % Initial estimate when no RR is available.
params.t.shortRrLimit = 1;  % Reference duration for the upper T search limit at short regular RR intervals.
params.t.minInitialRr = 0.5;  % Lower initial RR limit and replacement for an out-of-range estimate.
params.t.maxInitialRr = 1.5;  % Upper initial RR limit.
params.t.minRrRatio = 0.5;  % Lower relative RR limit for updating the estimate.
params.t.maxRrRatio = 1.5;  % Upper relative RR limit for updating the estimate.
params.t.rrSmoothingFactor = 0.2;  % Weight of the new RR in the exponential average.
params.t.minDelayAfterQrs = 0.1;  % Earliest search time after the main QRS mark.
params.t.minDelayAfterS = 0.05;  % Earliest search time after S.
params.t.marginBeforeNextQrs = 0.24;  % Maximum margin before the next QRS.
params.t.marginRrFraction = 0.4;  % Fraction of the next RR reserved before the next QRS.
params.t.windowEndFactor = 0.6;  % Scale the RR duration used to set the end of the T search.
params.t.minWindow = 0.1;  % Minimum usable T search duration.
params.t.maxPeakSeparation = 0.2;  % Maximum spacing from the dominant T slope to a neighboring slope.
params.t.onsetFactor = 4;  % Slope divisor for T onset.
params.t.offsetFactor = 2.5;  % Slope divisor for T offset.
params.t.boundaryWindow = 0.12;  % Search span from each outer T slope.

if nargin == 0
    return;
end

% Merge only known fields. Validate coupled windows after both are set.
if ~isstruct(overrides) || ~isscalar(overrides)
    error('waveletparams:InvalidParams', 'Supply a scalar parameter struct.');
end
for group = string(fieldnames(overrides)).'
    if ~isfield(params, group) || ~isstruct(overrides.(group)) || ~isscalar(overrides.(group))
        error('waveletparams:InvalidGroup', 'Unknown or invalid parameter group "%s".', group);
    end
    for field = string(fieldnames(overrides.(group))).'
        if ~isfield(params.(group), field)
            error('waveletparams:UnknownField', 'Unknown parameter %s.%s.', group, field);
        end
        params.(group).(field) = validateSetting(group, field, overrides.(group).(field));
    end
end

if params.p.windowLookback + eps(params.p.windowLookback) < params.p.marginBeforeQrs + params.p.minWindow
    error('waveletparams:InvalidWindow', 'The nominal P window must span at least p.minWindow.');
end
if params.t.minInitialRr > params.t.maxInitialRr || params.t.minRrRatio >= params.t.maxRrRatio
    error('waveletparams:InvalidRr', 'Check the initial and relative RR limits.');
end
end


%% VALIDATESETTING
function value = validateSetting(group, field, value)
% VALIDATESETTING Check one wavelet setting and normalize its numeric type.
%
%   VALUE = VALIDATESETTING(GROUP, FIELD, VALUE) returns a double scalar
%   or a row of four RMS multipliers in increasing scale order.

valid = isnumeric(value) && isreal(value) && all(isfinite(value(:)));
if valid
    value = double(value);
    if field == "thresholds"
        valid = isvector(value) && numel(value) == 4 && all(value > 0);
        value = value(:).';
    else
        valid = isscalar(value);
        if valid
            switch field
                case "maxLogThreshold"
                    valid = true;
                case "refractoryReduction"
                    valid = value >= 0 && value < 1;
                case {"fastRrFraction", "notchFraction", "preFraction", ...
                      "postFraction", "outerPreFraction", "outerPostFraction", ...
                      "secondaryPeakFraction", "rrSmoothingFactor", "marginRrFraction"}
                    valid = value >= 0 && value <= 1;
                case {"logMargin", "minPreviousRr", "detectionFraction", ...
                      "marginBeforeQrs", "minDelayAfterQrs", "minDelayAfterS", ...
                      "marginBeforeNextQrs"}
                    valid = value >= 0;
                case {"redundancyPeakRatio", "peakRatio"}
                    valid = value > 1;
                case {"qOnsetFactor", "rOnsetFactor", "rOffsetFactor", ...
                      "sOffsetFactor", "onsetFactor", "offsetFactor"}
                    valid = value >= 1;
                otherwise
                    valid = value > 0;
            end
        end
    end
end
if ~valid
    error('waveletparams:InvalidValue', 'Invalid value for %s.%s.', group, field);
end
end
