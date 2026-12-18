import TearHost

serveTests([
    AnyTearTest(GovernorModel()),
    AnyTearTest(DiagnosticsModel()),
    AnyTearTest(VolumeModel()),
    AnyTearTest(PowerModel()),
    AnyTearTest(DisplayStabilityModel())
])
