import Testing
@testable import NotchApp

@Suite struct SideButtonTests {
    @Test func backAndForwardMoveOneTab() {
        #expect(NotchWindowController.tabStep(forButton: 3) == -1)
        #expect(NotchWindowController.tabStep(forButton: 4) == 1)
    }

    /// Left, right, middle, and the extra buttons some mice have keep doing what they do.
    @Test(arguments: [0, 1, 2, 5, 6]) func otherButtonsAreLeftAlone(_ number: Int) {
        #expect(NotchWindowController.tabStep(forButton: number) == nil)
    }
}
