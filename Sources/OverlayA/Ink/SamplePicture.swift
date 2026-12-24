/// For the gallery and the tests: what a free drawing can hold.
enum SamplePicture {
  static let night = """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 780 500">
    <defs>
    <radialGradient id="m" cx="38%" cy="32%" r="75%"><stop offset="0" stop-color="#fffdf0"/><stop offset=".55" stop-color="#ffdc7c"/><stop offset="1" stop-color="#e08a2e"/></radialGradient>
    <linearGradient id="a" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#8ed8ff"/><stop offset="1" stop-color="#0d3f91"/></linearGradient>
    <linearGradient id="b" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#3f8fd6" stop-opacity=".95"/><stop offset="1" stop-color="#071f56"/></linearGradient>
    <filter id="g" x="-60%" y="-60%" width="220%" height="220%"><feGaussianBlur stdDeviation="22"/></filter>
    </defs>
    <path d="M598 60a92 92 0 1 0 74 148a76 76 0 0 1-74-148z" fill="#ffcf66" opacity=".55" filter="url(#g)"/>
    <path d="M598 60a92 92 0 1 0 74 148a76 76 0 0 1-74-148z" fill="url(#m)"/>
    <path d="M150 92c3 17 8 22 25 26c-17 4-22 9-25 27c-4-18-9-23-26-27c17-4 22-9 26-26z" fill="#fff6d2"/>
    <path d="M318 54c2 10 5 13 15 15c-10 3-13 6-15 16c-3-10-6-13-16-16c10-2 13-5 16-15z" fill="#ffe9a8"/>
    <path d="M70 214c2 8 4 10 12 12c-8 2-10 5-12 13c-2-8-5-11-13-13c8-2 11-4 13-12z" fill="#fff"/>
    <path d="M0 356C70 300 118 312 176 350S300 402 372 348S520 286 600 340S720 382 780 338V500H0Z" fill="url(#a)"/>
    <path d="M176 350c-40-34-92-34-126-6c40-14 78-10 98 16c10 13 34 14 28-10z" fill="#fff" opacity=".85"/>
    <path d="M600 340c-44-36-98-32-130-4c42-14 82-6 100 20c12 14 38 10 30-16z" fill="#fff" opacity=".8"/>
    <path d="M0 420C96 372 170 392 246 420S420 462 520 414S700 384 780 424V500H0Z" fill="url(#b)"/>
    <path d="M352 398c24 12 62 12 88-2c-6 24-20 34-44 34s-38-10-44-32z" fill="#7a3b1d"/>
    <path d="M394 394c2-34 1-62-3-88c26 20 40 48 42 82c-14 6-26 7-39 6z" fill="#fff3dc"/>
    <path d="M388 392c-16-2-26-4-34-8c6-26 16-44 33-58c4 22 4 42 1 66z" fill="#f7c9a0"/>
    <text x="40" y="300" font-family="Snell Roundhand" font-size="46" fill="#fff">Gute Nacht</text>
    </svg>
    """
}
