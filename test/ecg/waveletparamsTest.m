classdef waveletparamsTest < matlab.unittest.TestCase
    properties (TestParameter)
        caseId = getBiosiglibConformanceCaseIds('ecg.waveletparams')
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
            params = waveletparams();
            outputs = struct();
            for group = string(fieldnames(params)).'
                for field = string(fieldnames(params.(group))).'
                    id = group + "_" + lower(regexprep(field, '([a-z0-9])([A-Z])', '$1_$2'));
                    outputs.(id) = params.(group).(field);
                end
            end
            tc.verifyNumElements(fieldnames(outputs), numel(c.expected_outputs));
            verifyBiosiglibExpectedOutputs(tc, outputs, c);
        end

        function testIndependentSettings(tc)
            expected = waveletparams();
            expected.qrs.maxOffsetFromRPrime = 0.05;
            expected.p.secondaryPeakFraction = 0.2;
            expected.detection.thresholds = [1 1 1 0.5];
            partial.qrs.maxOffsetFromRPrime = 0.05;
            partial.p.secondaryPeakFraction = 0.2;
            partial.detection.thresholds = [1 1 1 0.5].';
            tc.verifyEqual(waveletparams(partial), expected);
            tc.verifyEqual(waveletparams(expected), expected);
            tc.verifyEqual(waveletparams(struct()), waveletparams());
        end

        function testReuseAndDefaults(tc)
            data = loadBiosiglibFixtureTable('ecg.medicom_mtd.ecg_respiration', ...
                'signal_table', 'ecg');
            ecg = data.ecg(1:2048);
            fs = 256;
            bank = waveletbank(fs);
            defaults = waveletparams();
            [r, qrs, w] = wavedet(ecg, fs);
            [r2, qrs2, w2] = wavedet(ecg, fs, 'FilterBank', bank, 'Params', defaults);
            tc.verifyEqual(r2, r);
            tc.verifyEqual(qrs2, qrs);
            tc.verifyEqual(w2, w);
            tc.verifyEqual(wavedel(ecg, fs, qrs, w, 'Params', defaults), wavedel(ecg, fs, qrs));

            partial.t.detectionFraction = 0.8;
            full = waveletparams(partial);
            reused = wavedel(ecg, fs, qrs, w, 'FilterBank', bank, 'RefineQRS', false, 'Params', partial);
            tc.verifyEqual(reused, wavedel(ecg, fs, qrs, 'Params', full, 'RefineQRS', false));
            tc.verifyEqual(reused.qrsTimes, qrs);
            tc.verifyEqual(wavedet(ecg, fs, 'Params', partial), r);
        end

        function testThresholdsAndRefinement(tc)
            data = loadBiosiglibFixtureTable('ecg.medicom_mtd.wavedet_reversed_excerpt', ...
                'signal_table', 'ecg');
            ecg = data.ecg;
            fs = 128;
            [~, qrs, w] = wavedet(ecg, fs);
            strict.detection.thresholds = 100 * ones(1, 4);
            strict.searchback.thresholds = 100 * ones(1, 4);
            [~, filtered] = wavedet(ecg, fs, 'Params', strict);
            tc.verifyEmpty(filtered);

            % A sub-sample radius cannot form an opposite-slope pair.
            supplied = qrs + 1/fs;
            narrow.refinement.halfWindow = 0.1/fs;
            unchanged = wavedel(ecg, fs, supplied, w, 'Params', narrow);
            refined = wavedel(ecg, fs, supplied, w);
            tc.verifyEqual(unchanged.qrsTimes, supplied);
            tc.verifyNotEqual(refined.qrsTimes, supplied);
        end

        function testInvalidSettings(tc)
            tc.verifyError(@() waveletparams([]), 'waveletparams:InvalidParams');
            tc.verifyError(@() waveletparams(struct('state', 1)), 'waveletparams:InvalidGroup');
            typo.qrs.halfWindw = 0.12;
            tc.verifyError(@() wavedel(zeros(512, 1), 256, [], 'Params', typo), ...
                'waveletparams:UnknownField');
            for value = {0, -1, NaN, Inf, [1 2], true, '1'}
                bad.detection.refractoryPeriod = value{1};
                tc.verifyError(@() wavedet(zeros(512, 1), 256, 'Params', bad), ...
                    'waveletparams:InvalidValue');
            end
            short.detection.thresholds = [1 1 1];
            tc.verifyError(@() waveletparams(short), 'waveletparams:InvalidValue');
            invalid.p.windowLookback = 0.12;
            tc.verifyError(@() waveletparams(invalid), 'waveletparams:InvalidWindow');
            limits.t.minRrRatio = 2;
            tc.verifyError(@() waveletparams(limits), 'waveletparams:InvalidRr');
            reduction.detection.refractoryReduction = 1;
            tc.verifyError(@() waveletparams(reduction), 'waveletparams:InvalidValue');
        end
    end
end
