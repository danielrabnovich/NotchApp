import NotchKit
import Testing

/// What the updater compares: GitHub tags and Info.plist versions.
struct ReleaseVersionTests {
    private func v(_ s: String) -> ReleaseVersion { ReleaseVersion(s)! }

    @Test func numbersCompareAsNumbers() {
        #expect(v("1.10.0") > v("1.9.2"))
        #expect(v("2.0") > v("1.99.99"))
        #expect(v("1.12.1") > v("1.12"))
        #expect(v("1.12.0") == v("1.12"))
    }

    @Test func tagsMayStartWithV() {
        #expect(v("v1.13.0") == v("1.13.0"))
        #expect(v("V2") == v("2.0.0"))
    }

    @Test func aPrereleaseComesBeforeItsRelease() {
        #expect(v("1.13.0-beta.1") < v("1.13.0"))
        #expect(v("1.13.0-beta.1") > v("1.12.9"))
        #expect(v("1.13.0-beta.2") > v("1.13.0-beta.1"))
        #expect(v("1.13.0-beta.10") > v("1.13.0-beta.9"))
        #expect(v("1.13.0-rc.1") > v("1.13.0-beta.5"))
        #expect(v("1.13.0-beta") < v("1.13.0-beta.1"))
        #expect(v("1.13.0-beta.1").isPrerelease)
        #expect(!v("1.13.0").isPrerelease)
    }

    @Test func buildMetadataIsIgnored() {
        #expect(v("1.13.0+abc") == v("1.13.0"))
    }

    @Test func junkIsRejected() {
        #expect(ReleaseVersion("") == nil)
        #expect(ReleaseVersion("latest") == nil)
        #expect(ReleaseVersion("1..2") == nil)
        #expect(ReleaseVersion("1.-2") == nil)
    }

    @Test func minimumSystemVersions() {
        #expect(ReleaseVersion.system((14, 2, 0), satisfies: "14.2"))
        #expect(ReleaseVersion.system((15, 0, 0), satisfies: "14.2"))
        #expect(!ReleaseVersion.system((14, 1, 9), satisfies: "14.2"))
        #expect(!ReleaseVersion.system((14, 7, 0), satisfies: "15"))
        #expect(ReleaseVersion.system((27, 3, 0), satisfies: nil))
        #expect(ReleaseVersion.system((27, 3, 0), satisfies: "garbage"))
    }

    @Test func descriptionRoundTrips() {
        #expect(v("v1.13.0-beta.2").description == "1.13.0-beta.2")
    }
}
