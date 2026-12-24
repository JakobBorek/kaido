import Testing

@testable import SnapshotKit

@Test func errorsAreDistinct() {
  // Stages need a screen and a running app, so scripts/gallery.sh is their real test.
  #expect("\(SnapshotError.noDisplay)" != "\(SnapshotError.windowsNotVisible)")
}
