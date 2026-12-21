import Foundation

// Runs every test and exits with 1 if any check failed.
// Usage: swift run RunTests

print("PentaxUtility tests")
await runTest("ContainerTests.testCommandContainer") { ContainerTests().testCommandContainer() }
await runTest("ContainerTests.testResponseContainer") { ContainerTests().testResponseContainer() }
await runTest("ContainerTests.testStripDataHeaderOnlyWhenItIsOne") { ContainerTests().testStripDataHeaderOnlyWhenItIsOne() }
await runTest("DatasetTests.testDeviceInfo") { try DatasetTests().testDeviceInfo() }
await runTest("DatasetTests.testBigEndianStringFromK1") { try DatasetTests().testBigEndianStringFromK1() }
await runTest("DatasetTests.testEnumerationDescriptor") { try DatasetTests().testEnumerationDescriptor() }
await runTest("DatasetTests.testSignedRangeDescriptor") { try DatasetTests().testSignedRangeDescriptor() }
await runTest("DatasetTests.testConditions") { try DatasetTests().testConditions() }
await runTest("ModelTests.testIdentify") { ModelTests().testIdentify() }
await runTest("ModelTests.testWhichBodiesConnectOverUSB") { ModelTests().testWhichBodiesConnectOverUSB() }
await runTest("ModelTests.testOlderPentaxBodyIsNamedInTheLog") { ModelTests().testOlderPentaxBodyIsNamedInTheLog() }
await runTest("TransferTests.testCandidateInfo") { try TransferTests().testCandidateInfo() }
await runTest("TransferTests.testUnsafeNamesAreRejected") { TransferTests().testUnsafeNamesAreRejected() }
await runTest("TransferTests.testUniqueURL") { TransferTests().testUniqueURL() }
await runTest("TransferTests.testAssemblerWithSeek") { try TransferTests().testAssemblerWithSeek() }
await runTest("TransferTests.testSecondBeginStartsTheFileOver") { try TransferTests().testSecondBeginStartsTheFileOver() }
await runTest("TransferTests.testBrokenPixelShiftLinkIsMended") { try TransferTests().testBrokenPixelShiftLinkIsMended() }
await runTest("TransferTests.testGoodDirectoryChainIsLeftAlone") { try TransferTests().testGoodDirectoryChainIsLeftAlone() }
await runTest("EngineTests.testConnectCaptureDownloadAndQuit") { try await EngineTests().testConnectCaptureDownloadAndQuit() }
await runTest("EngineTests.testDownloadFollowsTheCameraStartingTheFileOver") { try await EngineTests().testDownloadFollowsTheCameraStartingTheFileOver() }
await runTest("EngineTests.testControlsAndSetting") { try await EngineTests().testControlsAndSetting() }
await runTest("EngineTests.testPropertiesAreReadAndMissingOnesAreSkipped") { try await EngineTests().testPropertiesAreReadAndMissingOnesAreSkipped() }
await runTest("EngineTests.testWhiteBalanceIsWrittenOnlyWhenTheCameraListsIt") { try await EngineTests().testWhiteBalanceIsWrittenOnlyWhenTheCameraListsIt() }
await runTest("EngineTests.testUnknownModelFallsBackToBasicMode") { try await EngineTests().testUnknownModelFallsBackToBasicMode() }
await runTest("EngineTests.testBasicModeKnowsWhenTheCameraCantTakePhotos") { try await EngineTests().testBasicModeKnowsWhenTheCameraCantTakePhotos() }
await runTest("CameraInfoDatasetTests.testStorageInfo") { try CameraInfoDatasetTests().testStorageInfo() }
await runTest("CameraInfoDatasetTests.testPlaceholderStorage") { try CameraInfoDatasetTests().testPlaceholderStorage() }
await runTest("CameraInfoDatasetTests.testPhotosLeft") { try CameraInfoDatasetTests().testPhotosLeft() }
await runTest("CameraInfoDatasetTests.testBatteryReading") { try CameraInfoDatasetTests().testBatteryReading() }
await runTest("CameraClockTests.testFormatAndParse") { CameraClockTests().testFormatAndParse() }
await runTest("CameraClockTests.testBadClockTextIsRejected") { CameraClockTests().testBadClockTextIsRejected() }
await runTest("CameraClockTests.testPTPStringRoundTrip") { try CameraClockTests().testPTPStringRoundTrip() }
await runTest("CameraClockTests.testReadAndSetTheClock") { try await CameraClockTests().testReadAndSetTheClock() }
await runTest("CameraClockTests.testCameraWithoutAClock") { try await CameraClockTests().testCameraWithoutAClock() }
await runTest("CameraToolsEngineTests.testFocusCheckShotStaysOutOfTheSaveFolder") { try await CameraToolsEngineTests().testFocusCheckShotStaysOutOfTheSaveFolder() }
await runTest("CameraToolsEngineTests.testDarkFrameAndFineTuneShotsGoToTheirOwnFolders") { try await CameraToolsEngineTests().testDarkFrameAndFineTuneShotsGoToTheirOwnFolders() }
await runTest("CameraToolsEngineTests.testStackAndLensShotsGoToTheirOwnFoldersAfterAPause") { try await CameraToolsEngineTests().testStackAndLensShotsGoToTheirOwnFoldersAfterAPause() }
await runTest("ShotSequenceTests.testRawPlusJpegShotArrivesAsAPair") { try await ShotSequenceTests().testRawPlusJpegShotArrivesAsAPair() }
await runTest("ShotSequenceTests.testFocusAndNextShotWaitForTheShotOnItsWay") { try await ShotSequenceTests().testFocusAndNextShotWaitForTheShotOnItsWay() }
await runTest("ShotSequenceTests.testAShotThatGivesNoPhotoIsReported") { try await ShotSequenceTests().testAShotThatGivesNoPhotoIsReported() }
await runTest("ShotSequenceTests.testLensTestAndFocusStackShotsArriveAsPairs") { try await ShotSequenceTests().testLensTestAndFocusStackShotsArriveAsPairs() }
await runTest("ShotSequenceTests.testAMissedShotIsReportedToItsOwnTool") { try await ShotSequenceTests().testAMissedShotIsReportedToItsOwnTool() }
await runTest("ShotFilesTests.testRawPlusJpegWaitsForBothHalves") { ShotFilesTests().testRawPlusJpegWaitsForBothHalves() }
await runTest("ShotFilesTests.testALateHalfOfTheLastShotIsPassedOver") { ShotFilesTests().testALateHalfOfTheLastShotIsPassedOver() }
await runTest("ShotFilesTests.testOneFileFormats") { ShotFilesTests().testOneFileFormats() }
await runTest("ShotFilesTests.testAFileRenamedInTheSeriesFolderStillCountsForItsShot") { ShotFilesTests().testAFileRenamedInTheSeriesFolderStillCountsForItsShot() }
await runTest("ShotFilesTests.testLensTestMeasuresTheRawFile") { ShotFilesTests().testLensTestMeasuresTheRawFile() }
await runTest("CameraToolsEngineTests.testCameraInfoReport") { try await CameraToolsEngineTests().testCameraInfoReport() }
await runTest("MakerNoteTests.testJPEGWithAOCNote") { MakerNoteTests().testJPEGWithAOCNote() }
await runTest("MakerNoteTests.testPEFLittleEndianNote") { MakerNoteTests().testPEFLittleEndianNote() }
await runTest("MakerNoteTests.testBlankByteOrderFallsBackToTheFile") { MakerNoteTests().testBlankByteOrderFallsBackToTheFile() }
await runTest("MakerNoteTests.testDNGPrivateData") { MakerNoteTests().testDNGPrivateData() }
await runTest("MakerNoteTests.testAdobeWrappedNote") { MakerNoteTests().testAdobeWrappedNote() }
await runTest("MakerNoteTests.testSerialFromPentaxNote") { MakerNoteTests().testSerialFromPentaxNote() }
await runTest("MakerNoteTests.testSerialFromAOCNote") { MakerNoteTests().testSerialFromAOCNote() }
await runTest("MakerNoteTests.testNoSerialWhenTheFileHasNone") { MakerNoteTests().testNoSerialWhenTheFileHasNone() }
await runTest("MakerNoteTests.testOtherMakersHaveNoPentaxNotes") { MakerNoteTests().testOtherMakersHaveNoPentaxNotes() }
await runTest("MakerNoteTests.testDamagedFilesDoNotCrash") { MakerNoteTests().testDamagedFilesDoNotCrash() }
await runTest("MakerNoteTests.testShutterCountFormulaIsItsOwnInverse") { MakerNoteTests().testShutterCountFormulaIsItsOwnInverse() }
await runTest("LiveViewAnalysisTests.testHistogramAndClipping") { LiveViewAnalysisTests().testHistogramAndClipping() }
await runTest("LiveViewAnalysisTests.testPeakingMarksSharpEdgesOnly") { LiveViewAnalysisTests().testPeakingMarksSharpEdgesOnly() }
await runTest("LiveViewAnalysisTests.testFocusCheckCropStaysInside") { LiveViewAnalysisTests().testFocusCheckCropStaysInside() }
await runTest("HotPixelTests.testFindsBrightSpotsAndCountsASpreadSpotOnce") { HotPixelTests().testFindsBrightSpotsAndCountsASpreadSpotOnce() }
await runTest("HotPixelTests.testSensitivityChangesTheThreshold") { HotPixelTests().testSensitivityChangesTheThreshold() }
await runTest("HotPixelTests.testRGBAUsesTheBrightestChannel") { HotPixelTests().testRGBAUsesTheBrightestChannel() }
await runTest("HotPixelTests.testLitFrameIsFlagged") { HotPixelTests().testLitFrameIsFlagged() }
await runTest("HotPixelTests.testCountStopsAtTheMaximum") { HotPixelTests().testCountStopsAtTheMaximum() }
await runTest("HotPixelTests.testCompareFindsNewStillAndGone") { HotPixelTests().testCompareFindsNewStillAndGone() }
await runTest("HotPixelTests.testTinyOrShortInputDoesNotCrash") { HotPixelTests().testTinyOrShortInputDoesNotCrash() }
await runTest("DustFinderTests.testFindsDustAndLeavesTheEdgeOut") { DustFinderTests().testFindsDustAndLeavesTheEdgeOut() }
await runTest("DustFinderTests.testSensitivityDecidesTheFaintSpots") { DustFinderTests().testSensitivityDecidesTheFaintSpots() }
await runTest("DustFinderTests.testFalloffAndGradientAloneFindNothing") { DustFinderTests().testFalloffAndGradientAloneFindNothing() }
await runTest("DustFinderTests.testLargePhotoIsMeasuredSmallButReportedFullSize") { DustFinderTests().testLargePhotoIsMeasuredSmallButReportedFullSize() }
await runTest("DustFinderTests.testBusyDarkAndBrightPhotosAreFlagged") { DustFinderTests().testBusyDarkAndBrightPhotosAreFlagged() }
await runTest("DustFinderTests.testRGBAGivesTheSameSpots") { DustFinderTests().testRGBAGivesTheSameSpots() }
await runTest("DustFinderTests.testDepthIsAShareOfTheLightNearWhite") { DustFinderTests().testDepthIsAShareOfTheLightNearWhite() }
await runTest("DustFinderTests.testCompareFindsNewStillAndGone") { DustFinderTests().testCompareFindsNewStillAndGone() }
await runTest("DustFinderTests.testGradesAndVerdict") { DustFinderTests().testGradesAndVerdict() }
await runTest("DustFinderTests.testTinyOrShortInputDoesNotCrash") { DustFinderTests().testTinyOrShortInputDoesNotCrash() }
await runTest("SharpnessTests.testSharpScoresHigherThanBlurred") { SharpnessTests().testSharpScoresHigherThanBlurred() }
await runTest("SharpnessTests.testFlatPatchScoresZero") { SharpnessTests().testFlatPatchScoresZero() }
await runTest("SharpnessTests.testBestFindsThePeakBetweenSettings") { SharpnessTests().testBestFindsThePeakBetweenSettings() }
await runTest("SharpnessTests.testBestAtTheEdgeHasNoFit") { SharpnessTests().testBestAtTheEdgeHasNoFit() }
await runTest("SharpnessTests.testBestIgnoresEmptySettings") { SharpnessTests().testBestIgnoresEmptySettings() }
await runTest("NegativeConversionTests.testBaseIsTheClearFilm") { NegativeConversionTests().testBaseIsTheClearFilm() }
await runTest("NegativeConversionTests.testLevelsSpanEachChannel") { NegativeConversionTests().testLevelsSpanEachChannel() }
await runTest("NegativeConversionTests.testClearFilmBecomesBlackAndDenseBecomesWhite") { NegativeConversionTests().testClearFilmBecomesBlackAndDenseBecomesWhite() }
await runTest("NegativeConversionTests.testGreyComesOutGreyWithoutTheOrangeCast") { NegativeConversionTests().testGreyComesOutGreyWithoutTheOrangeCast() }
await runTest("NegativeConversionTests.testBlackAndWhiteGivesEqualChannels") { NegativeConversionTests().testBlackAndWhiteGivesEqualChannels() }
await runTest("NegativeConversionTests.testAdjustmentsMoveTheMiddle") { NegativeConversionTests().testAdjustmentsMoveTheMiddle() }
await runTest("NegativeConversionTests.testSampledBaseIsTheAverageAroundThePoint") { NegativeConversionTests().testSampledBaseIsTheAverageAroundThePoint() }
await runTest("NegativeConversionTests.testFourValuesPerPixelWork") { NegativeConversionTests().testFourValuesPerPixelWork() }
await runTest("NegativeConversionTests.testEmptyAndBlackInputDoNotCrash") { NegativeConversionTests().testEmptyAndBlackInputDoNotCrash() }
await runTest("NegativeConversionTests.testSRGBToLinear") { NegativeConversionTests().testSRGBToLinear() }
await runTest("NegativeConversionTests.testHotPixelBands") { NegativeConversionTests().testHotPixelBands() }
await runTest("SlantedEdgeTests.testMeasuresAKnownBlur") { SlantedEdgeTests().testMeasuresAKnownBlur() }
await runTest("SlantedEdgeTests.testSharperEdgeScoresHigher") { SlantedEdgeTests().testSharperEdgeScoresHigher() }
await runTest("SlantedEdgeTests.testEdgeRunningAcrossAndDarkToLight") { SlantedEdgeTests().testEdgeRunningAcrossAndDarkToLight() }
await runTest("SlantedEdgeTests.testRejectsStraightTwoEdgedAndFlatWindows") { SlantedEdgeTests().testRejectsStraightTwoEdgedAndFlatWindows() }
await runTest("SlantedEdgeTests.testFindsBothEdgesOfATurnedSquare") { SlantedEdgeTests().testFindsBothEdgesOfATurnedSquare() }
await runTest("SlantedEdgeTests.testMeasuresAnUnderexposedEdge") { SlantedEdgeTests().testMeasuresAnUnderexposedEdge() }
await runTest("SlantedEdgeTests.testMeasuresASharpEdgeThroughNoiseAndPaperTexture") { SlantedEdgeTests().testMeasuresASharpEdgeThroughNoiseAndPaperTexture() }
await runTest("SlantedEdgeTests.testMeasuresAnAliasedSharpEdge") { SlantedEdgeTests().testMeasuresAnAliasedSharpEdge() }
await runTest("SlantedEdgeTests.testMeasuresARaggedPrintedEdgeButNotABentOne") { SlantedEdgeTests().testMeasuresARaggedPrintedEdgeButNotABentOne() }
await runTest("SlantedEdgeTests.testLinearLuma") { SlantedEdgeTests().testLinearLuma() }
await runTest("SlantedEdgeTests.testZonesAndFalloff") { SlantedEdgeTests().testZonesAndFalloff() }
await runTest("SlantedEdgeTests.testFocusStackPlan") { SlantedEdgeTests().testFocusStackPlan() }
await runTest("SlantedEdgeTests.testFocusStackGapsUseTheSameCommands") { SlantedEdgeTests().testFocusStackGapsUseTheSameCommands() }
await runTest("SlantedEdgeTests.testFocusGapCheckVerdicts") { SlantedEdgeTests().testFocusGapCheckVerdicts() }
await runTest("ImageFormatsTests.testPentaxAndCommonFormatsAreCandidates") { ImageFormatsTests().testPentaxAndCommonFormatsAreCandidates() }
await runTest("ImageFormatsTests.testHiddenMetadataAndOtherFilesAreSkipped") { ImageFormatsTests().testHiddenMetadataAndOtherFilesAreSkipped() }
await runTest("ImageFormatsTests.testRawDetection") { ImageFormatsTests().testRawDetection() }
await runTest("ImageFormatsTests.testHiddenSubfoldersAreSkipped") { ImageFormatsTests().testHiddenSubfoldersAreSkipped() }
await runTest("SessionTests.testShotsAreOrderedByArrival") { SessionTests().testShotsAreOrderedByArrival() }
await runTest("SessionTests.testRawAndJpegPairBecomeOneShot") { SessionTests().testRawAndJpegPairBecomeOneShot() }
await runTest("SessionTests.testRawOnlyShotShowsRawEvenWhenJpegPreferred") { SessionTests().testRawOnlyShotShowsRawEvenWhenJpegPreferred() }
await runTest("SessionTests.testRewriteKeepsPlaceInSession") { SessionTests().testRewriteKeepsPlaceInSession() }
await runTest("SessionTests.testRemovingOneHalfOfPairKeepsShot") { SessionTests().testRemovingOneHalfOfPairKeepsShot() }
await runTest("SessionTests.testReplaceAllGroupsAndSorts") { SessionTests().testReplaceAllGroupsAndSorts() }
await runTest("StabilityTrackerTests.testGrowingFileWaitsThenBecomesReady") { StabilityTrackerTests().testGrowingFileWaitsThenBecomesReady() }
await runTest("StabilityTrackerTests.testEmptyFileNeverReady") { StabilityTrackerTests().testEmptyFileNeverReady() }
await runTest("StabilityTrackerTests.testVanishedFileIsGone") { StabilityTrackerTests().testVanishedFileIsGone() }
await runTest("StabilityTrackerTests.testTrackingTwiceDoesNotRestartTheClock") { StabilityTrackerTests().testTrackingTwiceDoesNotRestartTheClock() }
await runTest("LaunchOptionsTests.testFullscreenShStyleArguments") { LaunchOptionsTests().testFullscreenShStyleArguments() }
await runTest("LaunchOptionsTests.testLoopAndDisplay") { LaunchOptionsTests().testLoopAndDisplay() }
await runTest("LaunchOptionsTests.testSystemArgumentsAreIgnored") { LaunchOptionsTests().testSystemArgumentsAreIgnored() }
await runTest("LaunchOptionsTests.testTildeIsExpanded") { LaunchOptionsTests().testTildeIsExpanded() }

await runTest("PixelShiftTests.testCandidatesForBayerSensorsOnly") { PixelShiftTests().testCandidatesForBayerSensorsOnly() }
await runTest("PixelShiftTests.testFindsHowTheFramesWereShifted") { PixelShiftTests().testFindsHowTheFramesWereShifted() }
await runTest("PixelShiftTests.testStillSceneMergesToFullColour") { PixelShiftTests().testStillSceneMergesToFullColour() }
await runTest("PixelShiftTests.testMovementIsFoundAndFilledFromOneFrame") { PixelShiftTests().testMovementIsFoundAndFilledFromOneFrame() }
await runTest("PixelShiftTests.testRenderAppliesBalanceExposureAndCurve") { PixelShiftTests().testRenderAppliesBalanceExposureAndCurve() }
await runTest("PixelShiftTests.testDownsampleAndUpright") { PixelShiftTests().testDownsampleAndUpright() }

await runTest("StarMeasureTests.testGaussianStarsMeasureTheirSize") { StarMeasureTests().testGaussianStarsMeasureTheirSize() }
await runTest("StarMeasureTests.testSharperStarsGiveASmallerNumber") { StarMeasureTests().testSharperStarsGiveASmallerNumber() }
await runTest("StarMeasureTests.testHotPixelAndEmptySkyGiveNoReading") { StarMeasureTests().testHotPixelAndEmptySkyGiveNoReading() }
await runTest("StarMeasureTests.testStarCutByTheEdgeIsSkipped") { StarMeasureTests().testStarCutByTheEdgeIsSkipped() }
await runTest("StarMeasureTests.testClippedStarIsLeftOutWhenOthersAreMeasured") { StarMeasureTests().testClippedStarIsLeftOutWhenOthersAreMeasured() }
await runTest("StarMeasureTests.testSweepIsCentredOnFocus") { StarMeasureTests().testSweepIsCentredOnFocus() }
await runTest("StarMeasureTests.testBestFocusIsTheBottomOfTheCurve") { StarMeasureTests().testBestFocusIsTheBottomOfTheCurve() }
await runTest("StarMeasureTests.testBestAtTheEndOfTheRangeIsFlagged") { StarMeasureTests().testBestAtTheEndOfTheRangeIsFlagged() }
await runTest("StarMeasureTests.testBestNextToTheEndIsFlagged") { StarMeasureTests().testBestNextToTheEndIsFlagged() }
await runTest("StarMeasureTests.testTheMoveToBestFocusLandsOnIt") { StarMeasureTests().testTheMoveToBestFocusLandsOnIt() }
await runTest("StarMeasureTests.testLinearLuma") { StarMeasureTests().testLinearLuma() }
await runTest("StarMeasureTests.testReturnToBestFocusArrivesTheWayTheSweepRan") { StarMeasureTests().testReturnToBestFocusArrivesTheWayTheSweepRan() }
await runTest("HealthLogTests.testBodyKeyMatchesTheCameraAndPhotoNames") { HealthLogTests().testBodyKeyMatchesTheCameraAndPhotoNames() }
await runTest("HealthLogTests.testBatteryPercentUsesTheStatedRange") { HealthLogTests().testBatteryPercentUsesTheStatedRange() }
await runTest("HealthLogTests.testOnlyChangesOrOldEntriesAreAdded") { HealthLogTests().testOnlyChangesOrOldEntriesAreAdded() }
await runTest("HealthLogTests.testSummaryTakesTheNewestOfEachReading") { HealthLogTests().testSummaryTakesTheNewestOfEachReading() }
await runTest("HealthLogTests.testShotsSinceGoByTheCountWhenAnOlderPhotoIsAddedLater") { HealthLogTests().testShotsSinceGoByTheCountWhenAnOlderPhotoIsAddedLater() }
await runTest("HealthLogTests.testOneShotIsSingular") { HealthLogTests().testOneShotIsSingular() }
await runTest("HealthLogTests.testCSVIsOldestFirstWithBatteryHealthNamed") { HealthLogTests().testCSVIsOldestFirstWithBatteryHealthNamed() }
await runTest("BodyIdentityTests.testSerialIsNormalized") { BodyIdentityTests().testSerialIsNormalized() }
await runTest("BodyIdentityTests.testBodyIDIsAKeyedHashOfTheSerial") { BodyIdentityTests().testBodyIDIsAKeyedHashOfTheSerial() }
await runTest("BodyIdentityTests.testSerialNeverPrints") { BodyIdentityTests().testSerialNeverPrints() }
await runTest("BodyIdentityTests.testFirstBodyOfAModelTakesTheOlderHistory") { BodyIdentityTests().testFirstBodyOfAModelTakesTheOlderHistory() }
await runTest("BodyIdentityTests.testNicknames") { BodyIdentityTests().testNicknames() }
await runTest("BodyIdentityTests.testLinkingFoldsASecondID") { BodyIdentityTests().testLinkingFoldsASecondID() }
await runTest("BodyIdentityTests.testDirectoryRoundTrips") { try BodyIdentityTests().testDirectoryRoundTrips() }
await runTest("LensTestReportTests.testMeasuredShotLogsEachRing") { LensTestReportTests().testMeasuredShotLogsEachRing() }
await runTest("LensTestReportTests.testMissingPlacesAreNamed") { LensTestReportTests().testMissingPlacesAreNamed() }
await runTest("LensTestReportTests.testFailureAndPixelShiftAreSaid") { LensTestReportTests().testFailureAndPixelShiftAreSaid() }
await runTest("LensTestReportTests.testEveryZoneHasATitle") { LensTestReportTests().testEveryZoneHasATitle() }
await runTest("LensTestReportTests.testDarkPaperIsCalledUnderexposed") { LensTestReportTests().testDarkPaperIsCalledUnderexposed() }
await runTest("LensTestReportTests.testShutterFollowsTheAperture") { LensTestReportTests().testShutterFollowsTheAperture() }
await runTest("LensTestReportTests.testHighISOIsNoted") { LensTestReportTests().testHighISOIsNoted() }
await runTest("HotPixelCheckTests.testHistoryStoreSavesAndLoadsNewestFirst") { try HotPixelCheckTests().testHistoryStoreSavesAndLoadsNewestFirst() }
await runTest("HotPixelCheckTests.testPreviousIsTheSameBodyAndSize") { HotPixelCheckTests().testPreviousIsTheSameBodyAndSize() }
await runTest("TestRunTests.testEachTestsRunsAreSavedApartNewestFirst") { try TestRunTests().testEachTestsRunsAreSavedApartNewestFirst() }
await runTest("TestRunTests.testBestFromTheSavedNumbers") { TestRunTests().testBestFromTheSavedNumbers() }
await runTest("TestRunTests.testSameLensNeedsTheSameNameAndFocalLength") { TestRunTests().testSameLensNeedsTheSameNameAndFocalLength() }

let failures = TestLog.shared.failureCount
print(failures == 0 ? "All \(TestLog.shared.testCount) tests passed" : "\(failures) checks failed")
exit(failures == 0 ? 0 : 1)
