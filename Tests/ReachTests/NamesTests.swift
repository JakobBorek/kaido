import Testing

@testable import Reach

@Suite struct NamesTests {
  @Test func aNameFitsWhatSomebodySaysForIt() {
    #expect(Names.fit("budget 2026", "Budget 2026") == 1)
    #expect(Names.fit("new playlist", "New Playlist…") == 1)
    #expect(Names.fit("the budget", "Budget 2026.xlsx") > 0.7)
    #expect(Names.fit("budget", "Holiday photos") == 0)
  }
}
