/// What people say, and what should happen. Everything after `=` is the command, and after `+` what's
/// left for the model.
enum Phrases {
  static let instant = """
    close all windows = press alt+super+w
    close everything = quitAll(except: [])
    quit everything = quitAll(except: [])
    open Safari = open Safari
    Open safari. = open Safari
    open up Safari = open Safari
    launch safari = open Safari
    start Safari = open Safari
    run Safari = open Safari
    fire up Safari = open Safari
    pull up Safari = open Safari
    bring up Safari = open Safari
    switch to Safari = open Safari
    switch over to Safari = open Safari
    go to Safari = open Safari
    please open Safari = open Safari
    can you open Safari = open Safari
    Can you open Safari? = open Safari
    could you please open Safari for me = open Safari
    would you open Safari please = open Safari
    hey, open Safari = open Safari
    hey Wingsuit, open Safari = open Safari
    um, open Safari = open Safari
    okay so open Safari now = open Safari
    I want you to open Safari = open Safari
    I'd like you to open Safari = open Safari
    let's open Safari = open Safari
    go ahead and open Safari = open Safari
    open the Safari app = open Safari
    open the Safari application please = open Safari
    open Safari right now = open Safari
    open Safari, thank you = open Safari
    OPEN SAFARI = open Safari
    open Calculator = open Calculator
    open calc app and = open Calculator
    open the calculator = open Calculator
    open my calendar = open Calendar
    open Notes = open Notes
    open the notes app = open Notes
    open mail = open Mail
    open my mail = open Mail
    open Messages = open Messages
    open iMessage = open Messages
    open Photos = open Photos
    open Music = open Music
    open iTunes = open Music
    open Maps = open Maps
    open Finder = open Finder
    open Terminal = open Terminal
    open Xcode = open Xcode
    open X code = open Xcode
    open VS Code = open Visual Studio Code
    open vscode = open Visual Studio Code
    open Visual Studio Code = open Visual Studio Code
    open Chrome = open Google Chrome
    open Google Chrome = open Google Chrome
    switch to Chrome = open Google Chrome
    open Word = open Microsoft Word
    open Microsoft Word = open Microsoft Word
    open Excel = open Microsoft Excel
    open Photoshop = open Adobe Photoshop 2026
    open Adobe Photoshop = open Adobe Photoshop 2026
    open settings = open System Settings
    open System Settings = open System Settings
    open system preferences = open System Settings
    open the settings = open System Settings
    open FaceTime = open FaceTime
    open face time = open FaceTime
    open garage band = open GarageBand
    open QuickTime = open QuickTime Player
    open the App Store = open App Store
    open activity monitor = open Activity Monitor
    open Whats App = open WhatsApp
    open Spotify = open Spotify
    open Spotfy = open Spotify
    open Calculater = open Calculator
    open activty monitor = open Activity Monitor
    open TextEdit = open TextEdit
    open Text Edit = open TextEdit
    Öffne Safari = open Safari
    öffne den Rechner bitte = open Calculator
    öffne Rechner = open Calculator
    starte Safari = open Safari
    abre Safari = open Safari
    abra a calculadora = open Calculator
    abre Definições = open System Settings
    open Calculator and add 2 and 2 = open Calculator + add 2 and 2
    open calculator and then add two and two = open Calculator + add two and two
    open Calculator, then compute 5 times 8 = open Calculator + compute 5 times 8
    open Safari and go to apple.com = open Safari + go to apple.com
    open Safari and search for flights to Lisbon = open Safari + search for flights to Lisbon
    open Notes, write a shopping list = open Notes + write a shopping list
    open Mail and find the message from Anna = open Mail + find the message from Anna
    open Notes and Calendar = open Notes + open Calendar
    open Safari. Then open a new tab = open Safari + open a new tab
    please open Music and play some jazz = open Music + play some jazz
    quit Safari = quit Safari
    quit the Safari app = quit Safari
    close Safari = quit Safari
    exit Spotify = quit Spotify
    please quit Mail = quit Mail
    close this tab = closeTab
    close the tab = closeTab
    close tab = closeTab
    close the current tab please = closeTab
    close this window = closeWindow
    close the window = closeWindow
    new tab = newTab
    open a new tab = newTab
    open a tab = newTab
    open a new tab and go to github.com = newTab + go to github.com
    new window = newWindow
    open a new window = newWindow
    reload = reload
    refresh = reload
    reload the page = reload
    refresh this page = reload
    reload it again = reload
    go back = goBack
    back = goBack
    go back a page = goBack
    go to the previous page = goBack
    go forward = goForward
    scroll down = scroll down 0.8
    scroll up = scroll up 0.8
    scroll down a bit = scroll down 0.3
    scroll a little down = scroll down 0.3
    scroll down a lot = scroll down 3.0
    scroll down one page = scroll down 1.0
    scroll down a page = scroll down 1.0
    scroll down three pages = scroll down 3.0
    scroll down 2 pages = scroll down 2.0
    scroll down further = scroll down 0.8
    scroll left = scroll left 0.8
    page down = scroll down 1.0
    scroll to the top = scrollToTop
    scroll to top = scrollToTop
    go to the top of the page = scrollToTop
    scroll all the way up = scrollToTop
    scroll to the bottom = scrollToBottom
    find invoice = find invoice
    find "invoice number" on this page = find invoice number
    find total amount on this page = find total amount
    search this page for refund policy = find refund policy
    zoom in = zoomIn
    zoom out = zoomOut
    actual size = actualSize
    full screen = toggleFullScreen
    make it full screen = toggleFullScreen
    exit full screen = toggleFullScreen
    minimize = minimizeWindow
    minimize this window = minimizeWindow
    volume up = volumeUp
    turn the volume up = volumeUp
    turn up the volume = volumeUp
    louder = volumeUp
    turn it down = volumeDown
    quieter please = volumeDown
    turn my Mac's volume up = volumeUp
    make the sound louder = volumeUp
    volume to 40 percent = setVolume 40
    set the volume to 50 percent = setVolume 50
    Volume 70%. = setVolume 70
    volume up to 80 percent = setVolume 80
    turn it down to twenty five percent = setVolume 25
    turn the volume to maximum = setVolume 100
    volume all the way down = setVolume 0
    set the Mac volume to a hundred = setVolume 100
    half volume = setVolume 50
    volume up 20 percent = changeVolume 20
    volume down by 15 = changeVolume -15
    turn it up by ten percent = changeVolume 10
    turn the volume down a bit = changeVolume -5
    a lot louder = changeVolume 25
    make it 100% loud = setVolume 100
    make Last Christmas 100% loud = setVolume 100
    can you make last Christmas one hundred percent loud please = setVolume 100
    make the music 60 percent loud = setVolume 60
    make 99 Luftballons 80 percent loud = setVolume 80
    turn Last Christmas up to 100 percent loud = setVolume 100
    mach Last Christmas 100 Prozent laut = setVolume 100
    mach es 50 prozent laut = setVolume 50
    lautstärke auf 30 prozent = setVolume 30
    mach die Musik leiser = volumeDown
    mute = mute
    mute the sound = mute
    unmute = unmute
    pause the music = playPause
    play = playPause
    play/pause = playPause
    resume the music = playPause
    type 'hello world' = type hello world
    type "hello world" = type hello world
    type “Dear Anna, how are you?” = type Dear Anna, how are you?
    type "hello" and press enter = type hello + press enter
    type hello = type hello
    type good morning everyone = type good morning everyone
    press command S = press super+s
    press cmd+S = press super+s
    press ⌘S = press super+s
    press ⇧⌘4 = press shift+super+4
    press control C = press ctrl+c
    press command shift T = press shift+super+t
    press enter = press Return
    press the enter key = press Return
    hit return = press Return
    hit escape = press Escape
    press tab = press Tab
    press the space bar = press space
    press page down = press Page_Down
    press the down arrow = press Down
    press arrow up = press Up
    press F5 = press F5
    press option left arrow = press alt+Left
    take a screenshot = takeScreenshot
    screenshot = takeScreenshot
    take a screenshot and send it to Anna = takeScreenshot + send it to Anna
    clear the drawings = clearDrawings
    remove all the annotations = clearDrawings
    clear the annotations please = clearDrawings
    """

  /// These belong to the model, or to nobody.
  static let forTheModel = """
    open the file Anna sent
    open the file
    open a file
    open my last document
    open the PDF from yesterday
    open the door
    open the second tab
    open the link
    open the email from Tom
    open Safari in a private window
    open Safari with two tabs
    open Safari if it isn't running
    open apple.com
    open google.com in Safari
    open the project folder
    open the page about refunds
    open the notes from yesterday
    open Notes from last week
    open the picture of the cat
    open the photo
    open something to write with
    open an app for drawing
    open sulfur
    open safe
    open male
    open note
    open box
    don't open Safari
    do not open Safari
    never open Safari again without asking
    how do I open Safari
    why did you open Safari
    did you open Safari
    is Safari open
    Safari
    Safari is slow
    I opened Safari and it crashed
    when Safari opens, log in
    after opening Safari close it
    show me my messages
    show my mail
    start the music
    start a timer for five minutes
    start a new email
    start writing
    start over
    run the report
    run the tests
    go to my last email
    go to the settings page of this site
    go to google.com
    go to page 5
    bring up the invoice from May
    switch to dark mode
    switch to the other window
    switch to the second desktop
    switch the lights off
    close the deal
    close all the tabs except this one
    close the dialog
    close the popup
    close it
    quit
    quit smoking tips
    exit the building
    new
    new email
    new document
    new folder on the desktop
    new message to Anna
    reload the database
    refresh my memory on this
    refresh the token
    go back to the email
    go back to what you were doing
    go back two steps
    back up my files
    back to work
    forward this email to Tom
    forward the message
    scroll
    scroll until you see the prices
    scroll down until you find the button
    scroll down to the comments
    scroll through my photos
    scroll the list on the left
    scroll up and down
    keep scrolling
    find me a hotel
    find me a hotel in Lisbon
    find a cheap flight
    find the PDF Anna sent last week
    find my keys
    find out who wrote this
    find all invoices from May
    find files larger than a gigabyte
    find someone to fix my bike
    find where the settings are
    find the best restaurant nearby
    find it
    search for flights to Lisbon
    search the web for Swift tutorials
    search my mail for the invoice
    zoom
    zoom into the chart
    zoom call with Anna at five
    make the text bigger
    make a full screen presentation
    volume
    what's the volume
    set the volume to 150 percent
    make it loud
    make the logo 100 percent
    make Last Christmas louder
    make the ending of my essay less loud
    play Last Christmas 100 percent loud
    how loud is it
    it's 100 percent loud
    turn up the volume on YouTube
    turn it up to 11
    raise it by 10 percent
    set it to 50 percent
    turn off the lights
    turn on Bluetooth
    turn up the heating
    turn down the offer politely
    pause
    stop
    continue
    wait
    play some jazz
    play my workout playlist
    play the video about cats
    play chess with me
    type a letter to my landlord
    type up the meeting notes
    type the address from the email
    type my password
    type it into the search field
    type "hello" into the search field
    type in the box what I say
    type something nice
    write an email to Anna
    write hello
    press the send button
    press Send
    press OK
    press the button
    press the red button
    press a
    press and hold
    press release for the launch
    hit send
    hit the gym
    take a screenshot of the chart and crop it for the report
    take a break
    take me to the settings
    take a look at this
    take a picture
    clear the table
    clear my schedule
    clear the cache
    clear the notes
    remove the background
    remove the first row
    erase the disk
    delete this
    delete the drawings folder
    empty the trash
    send it
    send the email
    buy it
    what's on my screen
    what time is it
    circle the export button
    draw an arrow to the menu
    how do I export this
    explain this
    summarize this page
    translate this to German
    remind me to call mum
    call Anna
    book a table for two
    add 2 and 2
    2 plus 2
    make a chart from this table
    download all the PDFs on this page
    rename these files
    sort the table by price
    and
    please
    um
    ...
    mach das Licht aus
    öffne die Datei von Anna
    abre o ficheiro da Ana
    """
}
