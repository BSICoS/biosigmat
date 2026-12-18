classdef wavedelTest < matlab.unittest.TestCase
    properties (TestParameter)
        caseId = getBiosiglibConformanceCaseIds('ecg.wavedel')
    end

    methods (TestClassSetup)
        function addCodeToPath(tc)
            root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
            tc.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, 'src', 'ecg')));
        end
    end

    methods (Test)
        function testConformance(tc, caseId)
            c = loadBiosiglibConformanceCase(caseId);
            ecg = loadBiosiglibConformanceInput(c, 'ecg');
            fs = loadBiosiglibConformanceInput(c, 'sampling_frequency');
            if isfield(c, 'expected_error')
                verifyBiosiglibExpectedError(tc, @() wavedel(ecg, fs), c);
                return;
            end
            marks = loadBiosiglibConformanceInput(c, 'beat_times');
            options = {};
            if isfield(c.parameters, 'refine_qrs')
                options = {'RefineQRS', c.parameters.refine_qrs};
            end
            if isfield(c.parameters, 'params')
                params.t.detectionFraction = c.parameters.params.t.detection_fraction;
                options = [options {'Params', params}];
            end
            fiducials = wavedel(ecg, fs, marks, options{:});
            ids = {'r_wave_times', 'qrs_times', 'p_wave_onset_times', 'p_wave_times', ...
                'p_prime_wave_times', 'p_wave_offset_times', 'qrs_onset_times', ...
                'q_wave_times', 's_wave_times', 'r_prime_wave_times', 'qrs_offset_times', ...
                't_wave_onset_times', 't_wave_times', 't_prime_wave_times', 't_wave_offset_times'};
            names = {'rWaveTimes', 'qrsTimes', 'pWaveOnsetTimes', 'pWaveTimes', ...
                'pPrimeWaveTimes', 'pWaveOffsetTimes', 'qrsOnsetTimes', ...
                'qWaveTimes', 'sWaveTimes', 'rPrimeWaveTimes', 'qrsOffsetTimes', ...
                'tWaveOnsetTimes', 'tWaveTimes', 'tPrimeWaveTimes', 'tWaveOffsetTimes'};
            verifyBiosiglibExpectedOutputs(tc, fiducials, c, containers.Map(ids, names));
        end

        function testEmptyAndAllMissingShapes(tc)
            ecg = zeros(3*128, 1);
            empty = wavedel(ecg, 128, []);
            missing = wavedel(ecg, 128, [NaN NaN]);
            names = fieldnames(empty);
            tc.verifyNumElements(names, 15);
            for k = 1:numel(names)
                tc.verifySize(empty.(names{k}), [0 1]);
                tc.verifyEqual(missing.(names{k}), nan(2, 1));
            end
        end

        function testExternalSampleGrid(tc)
            ecg = zeros(3*128, 1);
            f = wavedel(ecg, 128, 4.5/128, 'RefineQRS', false);
            tc.verifyEqual(f.qrsTimes, 5/128);
            tc.verifyError(@() wavedel(ecg, 128, -0.1/128), 'wavedel:BeatOutOfBounds');
            tc.verifyError(@() wavedel(ecg, 128, (numel(ecg)-0.9)/128), 'wavedel:BeatOutOfBounds');
            tc.verifyError(@() wavedel(ecg, 128, [1 1+0.1/128]), 'wavedel:BeatOrder');
            tc.verifyError(@() wavedel(ecg, 128, [2 NaN 1]), 'wavedel:BeatOrder');
        end

        function testWaveletReuseAtExcerptBoundary(tc)
            % Fractional window limits must map to valid ECG samples without warnings.
            previousWarning = warning('error', 'MATLAB:colon:nonIntegerIndex');
            tc.addTeardown(@warning, previousWarning);
            data = loadBiosiglibFixtureTable('ecg.medicom_mtd.ecg_respiration', ...
                'signal_table', 'ecg');
            fs = 256;
            ecg = repmat(data.ecg, 3, 1);
            [r, qrs, wavelets] = wavedet(ecg, fs);
            [rOnly, qrsOnly] = wavedet(ecg, fs);
            tc.verifyEqual(rOnly, r);
            tc.verifyEqual(qrsOnly, qrs);
            % Include the overlap and both physical edges in a supplied list.
            marks = [0; qrs(qrs > 258 & qrs < 266) + 2/fs; (numel(ecg)-1)/fs];
            marks(4) = NaN;
            f = wavedel(ecg, fs, marks, wavelets);
            tc.verifyEqual(f, wavedel(ecg.', fs, marks.'));
            % Retained excerpts can be reused with the older bank metadata.
            oldWavelets = wavelets;
            oldWavelets.filters = struct('q_filters', {wavelets.filters.coefficients});
            tc.verifyEqual(wavedel(ecg, fs, marks, oldWavelets), f);
            tc.verifyError(@() wavedel(-ecg, fs, marks, wavelets), 'wavedel:WaveletMismatch');
        end
    end
end
