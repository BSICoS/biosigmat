classdef wavedetTest < matlab.unittest.TestCase
    properties (TestParameter)
        caseId = getBiosiglibConformanceCaseIds('ecg.wavedet')
        adaptedBankFs = {180, 256, 300, 1080}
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
            options = {};
            if isfield(c.parameters, 'params')
                params.detection.refractoryPeriod = c.parameters.params.detection.refractory_period;
                options = {'Params', params};
            end
            [r, qrs] = wavedet(ecg, fs, options{:});
            verifyBiosiglibExpectedOutputs(tc, struct('r_wave_times', r, 'qrs_times', qrs), c);
        end

        function testRowInputAndPrimaryOutput(tc)
            data = loadBiosiglibFixtureTable('ecg.medicom_mtd.wavedet_reversed_excerpt', ...
                'signal_table', 'ecg');
            [r, qrs, ~] = wavedet(data.ecg.', 128);
            tc.verifySize(r, [3 1]);
            tc.verifySize(qrs, size(r));
            tc.verifyEqual(wavedet(data.ecg, 128), r);
            tc.verifyEqual(isnan(r), [true; true; false]);
        end

        function testNoDetectedBeats(tc)
            [r, qrs] = wavedet(zeros(3*256, 1), 256);
            tc.verifySize(r, [0 1]);
            tc.verifySize(qrs, [0 1]);
        end

        function testSearchBackRecoversWeakQrs(tc)
            data = loadBiosiglibFixtureTable('ecg.medicom_mtd.ecg_respiration', ...
                'signal_table', 'ecg');
            fs = 256;
            ecg = data.ecg(1:10*fs);
            t = (0:numel(ecg)-1).'/fs;
            weakBeat = (1427-1)/fs;
            % Reduce the eighth QRS to 40% amplitude, tapering into the
            % surrounding ECG. Search-back recovers it at its original sample.
            taper = max(0, min(1, (0.22 - abs(t-weakBeat))/0.07));
            [~, qrs] = wavedet(ecg.*(1 - 0.6*taper), fs);
            tc.verifyEqual(qrs(abs(qrs-weakBeat) < 0.25), weakBeat);
        end

        function testAdaptedBankSampleAlignment(tc, adaptedBankFs)
            % An impulse at two seconds centers every differentiating
            % wavelet on that sample, across sampling frequencies.
            ecg = zeros(4*adaptedBankFs + 1, 1);
            ecg(2*adaptedBankFs + 1) = 1;
            [r, qrs, wavelets] = wavedet(ecg, adaptedBankFs);
            tc.verifyEqual(r, 2);
            tc.verifyEqual(qrs, 2);
            coefficients = wavelets.blocks(1).coefficients;
            tc.verifyGreaterThan(max(abs(coefficients), [], 1), 0);
            tc.verifyEqual(coefficients, -flipud(coefficients), 'AbsTol', 1e-12);
        end

        function testAdaptedBankIsolation(tc, adaptedBankFs)
            ecg = zeros(4*adaptedBankFs + 1, 1);
            ecg(2*adaptedBankFs + 1) = 1;
            [~, ~, first] = wavedet(ecg, adaptedBankFs);
            [~, ~, second] = wavedet(-ecg, adaptedBankFs);
            tc.verifyEqual(second.blocks(1).coefficients, -first.blocks(1).coefficients);

            % Modifying a returned filter must not affect another recording.
            kernel = first.filters.coefficients{1};
            first.filters.coefficients{1} = 2*kernel;
            tc.verifyEqual(second.filters.coefficients{1}, kernel);
            [~, ~, repeated] = wavedet(ecg, adaptedBankFs);
            tc.verifyEqual(repeated.blocks, first.blocks);
        end

        function testAdaptedBankExcerptEdges(tc)
            data = loadBiosiglibFixtureTable('ecg.medicom_mtd.ecg_respiration', ...
                'signal_table', 'ecg');
            fs = 256;
            ecg = data.ecg(1:3*fs);
            [~, ~, wavelets] = wavedet(ecg, fs);
            for k = 1:5
                kernel = wavelets.filters.coefficients{k};
                padding = zeros((numel(kernel)-1)/2, 1);
                % Direct convolution supplies exactly the rows with a full ECG window.
                expected = [padding; conv(ecg, kernel(:), 'valid'); padding];
                tc.verifyEqual(wavelets.blocks(1).coefficients(:, k), expected, 'AbsTol', 1e-12);
            end
        end
    end
end
