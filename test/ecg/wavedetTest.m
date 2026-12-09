classdef wavedetTest < matlab.unittest.TestCase
    properties (TestParameter)
        caseId = getBiosiglibConformanceCaseIds('ecg.wavedet')
        designedBankFs = {256, 300, 1080}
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
            [r, qrs] = wavedet(ecg, fs);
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

        function testDesignedBankSampleAlignment(tc, designedBankFs)
            % An impulse at two seconds centers every differentiating
            % wavelet on that sample, for both saved and generated banks.
            ecg = zeros(4*designedBankFs + 1, 1);
            ecg(2*designedBankFs + 1) = 1;
            [r, qrs, wavelets] = wavedet(ecg, designedBankFs);
            tc.verifyEqual(r, 2);
            tc.verifyEqual(qrs, 2);
            coefficients = wavelets.blocks(1).coefficients;
            tc.verifyGreaterThan(max(abs(coefficients), [], 1), 0);
            tc.verifyEqual(coefficients, -flipud(coefficients), 'AbsTol', 1e-12);
        end

        function testDesignedBankIsolation(tc, designedBankFs)
            ecg = zeros(4*designedBankFs + 1, 1);
            ecg(2*designedBankFs + 1) = 1;
            [~, ~, first] = wavedet(ecg, designedBankFs);
            [~, ~, second] = wavedet(-ecg, designedBankFs);
            tc.verifyEqual(second.blocks(1).coefficients, -first.blocks(1).coefficients);

            % Modifying a returned filter must not affect another recording.
            for stage = 1:2
                numerator = first.filters.scaleFilters(1).Stage(stage).Numerator;
                first.filters.scaleFilters(1).Stage(stage).Numerator = 2*numerator;
                tc.verifyEqual(second.filters.scaleFilters(1).Stage(stage).Numerator, numerator);
            end
            [~, ~, repeated] = wavedet(ecg, designedBankFs);
            tc.verifyEqual(repeated.blocks, first.blocks);
        end

        function testDesignedBankExcerptEdges(tc)
            data = loadBiosiglibFixtureTable('ecg.medicom_mtd.ecg_respiration', ...
                'signal_table', 'ecg');
            fs = 256;
            ecg = data.ecg(1:3*fs);
            [~, ~, wavelets] = wavedet(ecg, fs);
            for k = 1:5
                bank = wavelets.filters.scaleFilters(k);
                kernel = conv(bank.Stage(1).Numerator, bank.Stage(2).Numerator);
                padding = zeros((numel(kernel)-1)/2, 1);
                % Direct convolution supplies exactly the rows with a full ECG window.
                expected = [padding; conv(ecg, kernel(:), 'valid'); padding];
                tc.verifyEqual(wavelets.blocks(1).coefficients(:, k), expected, 'AbsTol', 1e-12);
            end
        end
    end
end
