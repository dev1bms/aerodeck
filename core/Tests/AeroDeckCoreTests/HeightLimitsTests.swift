import Testing
@testable import AeroDeckCore

/// K39 / brief item 1: the app ceiling and the controller fence are two values, the fence read from the controller.
@Suite struct HeightLimitsTests {
    // K43 (D87): DEV_OPTIONS value 2 (bit 1) and only that bit says VFR_HUD.alt is the controller's estimate.
    @Test func theEstimateIsSentOnlyWithValueTwo() {
        #expect(HeightLimits.controllerSendsEstimate([:]) == nil)
        #expect(HeightLimits.controllerSendsEstimate(["DEV_OPTIONS": 0]) == false)
        #expect(HeightLimits.controllerSendsEstimate(["DEV_OPTIONS": 1]) == false)
        #expect(HeightLimits.controllerSendsEstimate(["DEV_OPTIONS": 2]) == true)
        #expect(HeightLimits.controllerSendsEstimate(["DEV_OPTIONS": 3]) == true)
    }

    let b32: [String: Float] = ["FENCE_ENABLE": 1, "FENCE_TYPE": 1, "FENCE_ALT_MAX": 1.7, "FENCE_MARGIN": 0.5]

    @Test func theFenceComesFromTheControllerNotFromTheProfile() {
        let l = HeightLimits(appCeiling: 1.2, parameters: b32)
        #expect(abs(l.controllerStop! - 1.2) < 0.01 && abs(l.controllerFence! - 1.7) < 0.01)
        #expect(l.short == "app ceiling 1.2 m · controller fence 1.7 m")
        #expect(l.controllerLine.contains("limits the climb from 1.2 m and lands above 1.7 m"))
        #expect(!l.appAboveController)
        // a controller set differently shows its own values
        var other = b32; other["FENCE_ALT_MAX"] = 3; other["FENCE_MARGIN"] = 1
        #expect(HeightLimits(appCeiling: 1.2, parameters: other).short == "app ceiling 1.2 m · controller fence 3.0 m")
    }

    @Test func noFenceIsNotShownAsOne() {
        #expect(HeightLimits(appCeiling: 1.2, parameters: [:]).controllerFence == nil)
        #expect(HeightLimits(appCeiling: 1.2, parameters: [:]).short.contains("not read"))
        var off = b32; off["FENCE_ENABLE"] = 0
        #expect(HeightLimits(appCeiling: 1.2, parameters: off).controllerStop == nil)
        var circle = b32; circle["FENCE_TYPE"] = 2
        #expect(HeightLimits(appCeiling: 1.2, parameters: circle).controllerFence == nil, "a circle fence is no height limit")
    }

    @Test func anAppCeilingOverTheControllerStopIsFlagged() {
        #expect(HeightLimits(appCeiling: 1.5, parameters: b32).appAboveController)
    }
}
