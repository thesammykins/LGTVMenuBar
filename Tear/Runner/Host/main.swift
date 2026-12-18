import TearHost

serveTests([
    AnyTearTest(GovernorModel()),
    AnyTearTest(DiagnosticsModel()),
    AnyTearTest(PowerModel()),
    AnyTearTest(DisplayStabilityModel())
])
