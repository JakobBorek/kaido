import SnapshotKit
import WingsuitCore

// Only the interface modules in the current selection are linked in. See Package.swift.
#if canImport(OverlayA)
  import OverlayA
#endif
#if canImport(OverlayB)
  import OverlayB
#endif
#if canImport(ShellUI)
  import ShellUI
#endif
#if canImport(SetupUI)
  import SetupUI
#endif

var scenes: [GalleryScene] = []
#if canImport(OverlayA)
  scenes += OverlayAGallery.scenes
#endif
#if canImport(OverlayB)
  scenes += OverlayBGallery.scenes
#endif
#if canImport(ShellUI)
  scenes += ShellUIGallery.scenes
#endif
#if canImport(SetupUI)
  scenes += SetupUIGallery.scenes
#endif
GalleryRunner.run(scenes)
