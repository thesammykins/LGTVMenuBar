import TearHost

serveTests([
    AnyTearTest(GovernorModel()),
    AnyTearTest(DiagnosticsModel()),
    AnyTearTest(VolumeModel()),
    AnyTearTest(PictureModel()),
    AnyTearTest(PowerModel()),
    AnyTearTest(DisplayStabilityModel())
])
