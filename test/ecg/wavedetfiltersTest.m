classdef wavedetfiltersTest < matlab.unittest.TestCase
    properties (TestParameter)
        caseId = getBiosiglibConformanceCaseIds('ecg.wavedetfilters')
        samplingFrequency = {128, 250, 256, 300}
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
            fs = loadBiosiglibConformanceInput(c, 'sampling_frequency');
            bank = wavedetfilters(fs);
            outputs = struct('bank_sampling_frequency', bank.fs, ...
                'alignment_delays', bank.delays);
            for scale = 1:5
                outputs.(sprintf('scale_%d_coefficients', scale)) = bank.coefficients{scale};
            end
            verifyBiosiglibExpectedOutputs(tc, outputs, c);
        end

        function testReuseAcrossRecordings(tc, samplingFrequency)
            fs = samplingFrequency;
            data = loadBiosiglibFixtureTable('ecg.medicom_mtd.ecg_respiration', ...
                'signal_table', 'ecg');
            ecg = data.ecg(1:2048);
            bank = wavedetfilters(fs);
            for polarity = [1 -1]
                signal = polarity * ecg;
                [r, qrs, wavelets] = wavedet(signal, fs);
                [rWithBank, qrsWithBank, retained] = wavedet(signal, fs, 'FilterBank', bank);
                tc.verifyNotEmpty(qrs);
                tc.verifyEqual(rWithBank, r);
                tc.verifyEqual(qrsWithBank, qrs);
                tc.verifyEqual(retained.blocks, wavelets.blocks);

                % Use external marks and keep their original sample positions.
                marks = qrs + 1/fs;
                marks(2) = NaN;
                direct = wavedel(signal, fs, marks, 'RefineQRS', false);
                tc.verifyEqual(wavedel(signal, fs, marks, 'FilterBank', bank, ...
                    'RefineQRS', false), direct);
                tc.verifyEqual(wavedel(signal, fs, marks, retained, 'RefineQRS', false, ...
                    'FilterBank', bank), direct);
            end
        end

        function testReturnedWaveletsOwnTheirFilters(tc)
            fs = 256;
            ecg = zeros(4*fs+1, 1);
            ecg(2*fs+1) = 1;
            bank = wavedetfilters(fs);
            [~, ~, wavelets] = wavedet(ecg, fs, 'FilterBank', bank);
            numerator = bank.scaleFilters(1).Stage(1).Numerator;
            wavelets.filters.scaleFilters(1).Stage(1).Numerator = 2*numerator;
            tc.verifyEqual(bank.scaleFilters(1).Stage(1).Numerator, numerator);
            [~, ~, repeated] = wavedet(ecg, fs, 'FilterBank', bank);
            tc.verifyEqual(repeated.blocks, wavelets.blocks);
        end

        function testWrongSamplingFrequency(tc)
            bank = wavedetfilters(250);
            ecg = zeros(1024, 1);
            [~, qrs, wavelets] = wavedet(ecg, 256);
            invalid = 'wavedet:InvalidFilterBank';
            tc.verifyError(@() wavedet(ecg, 256, 'FilterBank', bank), invalid);
            tc.verifyError(@() wavedel(ecg, 256, NaN, 'FilterBank', bank), invalid);
            tc.verifyError(@() wavedel(ecg, 256, qrs, wavelets, 'FilterBank', bank), invalid);
        end
    end
end
