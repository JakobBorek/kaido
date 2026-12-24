/// X11's names for characters, which xdotool accepts as key names.
package enum Keysyms {
  /// `eacute`, `Cyrillic_ya` or `U20AC`. Nil when the name isn't one of X11's.
  static func character(named name: String) -> Character? {
    if let scalar = table[name] { return Character(scalar) }
    guard name.first == "U", (5...7).contains(name.count),
      let value = UInt32(name.dropFirst(), radix: 16), let scalar = UnicodeScalar(value)
    else { return nil }
    let character = Character(scalar)
    return character.isControl ? nil : character
  }

  package static let table: [String: UnicodeScalar] = {
    var table: [String: UnicodeScalar] = [:]
    let words = list.split(whereSeparator: \.isWhitespace)
    for index in stride(from: 0, to: words.count - 1, by: 2) {
      table[String(words[index])] = UInt32(words[index + 1], radix: 16).flatMap(UnicodeScalar.init)
    }
    return table
  }()

  /// Every character name in X.org's `keysymdef.h`, each followed by its code point. Left out are
  /// the few that people use for a key instead (`leftarrow`, `function`) and `hyphen`, which X11
  /// gives to the invisible soft hyphen.
  private static let list = """
    space 20 exclam 21 quotedbl 22 numbersign 23 dollar 24 percent 25 ampersand 26 apostrophe 27
    quoteright 27 parenleft 28 parenright 29 asterisk 2A plus 2B comma 2C minus 2D decimalpoint 2E
    period 2E slash 2F colon 3A semicolon 3B leftcaret 3C less 3C equal 3D greater 3E rightcaret
    3E question 3F at 40 bracketleft 5B backslash 5C bracketright 5D asciicircum 5E underbar 5F
    underscore 5F grave 60 quoteleft 60 braceleft 7B bar 7C braceright 7D asciitilde 7E
    nobreakspace A0 exclamdown A1 cent A2 sterling A3 currency A4 yen A5 brokenbar A6 section A7
    diaeresis A8 copyright A9 ordfeminine AA guillemetleft AB guillemotleft AB notsign AC
    registered AE macron AF overbar AF degree B0 plusminus B1 twosuperior B2 threesuperior B3
    acute B4 mu B5 paragraph B6 periodcentered B7 cedilla B8 onesuperior B9 masculine BA
    ordmasculine BA guillemetright BB guillemotright BB onequarter BC onehalf BD threequarters BE
    questiondown BF Agrave C0 Aacute C1 Acircumflex C2 Atilde C3 Adiaeresis C4 Aring C5 AE C6
    Ccedilla C7 Egrave C8 Eacute C9 Ecircumflex CA Ediaeresis CB Igrave CC Iacute CD Icircumflex
    CE Idiaeresis CF ETH D0 Eth D0 Ntilde D1 Ograve D2 Oacute D3 Ocircumflex D4 Otilde D5
    Odiaeresis D6 multiply D7 Ooblique D8 Oslash D8 Ugrave D9 Uacute DA Ucircumflex DB Udiaeresis
    DC Yacute DD THORN DE Thorn DE ssharp DF agrave E0 aacute E1 acircumflex E2 atilde E3
    adiaeresis E4 aring E5 ae E6 ccedilla E7 egrave E8 eacute E9 ecircumflex EA ediaeresis EB
    igrave EC iacute ED icircumflex EE idiaeresis EF eth F0 ntilde F1 ograve F2 oacute F3
    ocircumflex F4 otilde F5 odiaeresis F6 division F7 ooblique F8 oslash F8 ugrave F9 uacute FA
    ucircumflex FB udiaeresis FC yacute FD thorn FE ydiaeresis FF Amacron 100 amacron 101 Abreve
    102 abreve 103 Aogonek 104 aogonek 105 Cacute 106 cacute 107 Ccircumflex 108 ccircumflex 109
    Cabovedot 10A cabovedot 10B Ccaron 10C ccaron 10D Dcaron 10E dcaron 10F Dstroke 110 dstroke
    111 Emacron 112 emacron 113 Eabovedot 116 eabovedot 117 Eogonek 118 eogonek 119 Ecaron 11A
    ecaron 11B Gcircumflex 11C gcircumflex 11D Gbreve 11E gbreve 11F Gabovedot 120 gabovedot 121
    Gcedilla 122 gcedilla 123 Hcircumflex 124 hcircumflex 125 Hstroke 126 hstroke 127 Itilde 128
    itilde 129 Imacron 12A imacron 12B Ibreve 12C ibreve 12D Iogonek 12E iogonek 12F Iabovedot 130
    idotless 131 Jcircumflex 134 jcircumflex 135 Kcedilla 136 kcedilla 137 kappa 138 kra 138
    Lacute 139 lacute 13A Lcedilla 13B lcedilla 13C Lcaron 13D lcaron 13E Lstroke 141 lstroke 142
    Nacute 143 nacute 144 Ncedilla 145 ncedilla 146 Ncaron 147 ncaron 148 ENG 14A eng 14B Omacron
    14C omacron 14D Odoubleacute 150 odoubleacute 151 OE 152 oe 153 Racute 154 racute 155 Rcedilla
    156 rcedilla 157 Rcaron 158 rcaron 159 Sacute 15A sacute 15B Scircumflex 15C scircumflex 15D
    Scedilla 15E scedilla 15F Scaron 160 scaron 161 Tcedilla 162 tcedilla 163 Tcaron 164 tcaron
    165 Tslash 166 tslash 167 Utilde 168 utilde 169 Umacron 16A umacron 16B Ubreve 16C ubreve 16D
    Uring 16E uring 16F Udoubleacute 170 udoubleacute 171 Uogonek 172 uogonek 173 Wcircumflex 174
    wcircumflex 175 Ycircumflex 176 ycircumflex 177 Ydiaeresis 178 Zacute 179 zacute 17A Zabovedot
    17B zabovedot 17C Zcaron 17D zcaron 17E SCHWA 18F Obarred 19F Ohorn 1A0 ohorn 1A1 Uhorn 1AF
    uhorn 1B0 Zstroke 1B5 zstroke 1B6 EZH 1B7 Ocaron 1D1 ocaron 1D2 Gcaron 1E6 gcaron 1E7 schwa
    259 obarred 275 ezh 292 caron 2C7 breve 2D8 abovedot 2D9 ogonek 2DB doubleacute 2DD
    combining_grave 300 combining_acute 301 combining_tilde 303 combining_hook 309
    combining_belowdot 323 Greek_accentdieresis 385 Greek_ALPHAaccent 386 Greek_EPSILONaccent 388
    Greek_ETAaccent 389 Greek_IOTAaccent 38A Greek_OMICRONaccent 38C Greek_UPSILONaccent 38E
    Greek_OMEGAaccent 38F Greek_iotaaccentdieresis 390 Greek_ALPHA 391 Greek_BETA 392 Greek_GAMMA
    393 Greek_DELTA 394 Greek_EPSILON 395 Greek_ZETA 396 Greek_ETA 397 Greek_THETA 398 Greek_IOTA
    399 Greek_KAPPA 39A Greek_LAMBDA 39B Greek_LAMDA 39B Greek_MU 39C Greek_NU 39D Greek_XI 39E
    Greek_OMICRON 39F Greek_PI 3A0 Greek_RHO 3A1 Greek_SIGMA 3A3 Greek_TAU 3A4 Greek_UPSILON 3A5
    Greek_PHI 3A6 Greek_CHI 3A7 Greek_PSI 3A8 Greek_OMEGA 3A9 Greek_IOTAdiaeresis 3AA
    Greek_IOTAdieresis 3AA Greek_UPSILONdieresis 3AB Greek_alphaaccent 3AC Greek_epsilonaccent 3AD
    Greek_etaaccent 3AE Greek_iotaaccent 3AF Greek_upsilonaccentdieresis 3B0 Greek_alpha 3B1
    Greek_beta 3B2 Greek_gamma 3B3 Greek_delta 3B4 Greek_epsilon 3B5 Greek_zeta 3B6 Greek_eta 3B7
    Greek_theta 3B8 Greek_iota 3B9 Greek_kappa 3BA Greek_lambda 3BB Greek_lamda 3BB Greek_mu 3BC
    Greek_nu 3BD Greek_xi 3BE Greek_omicron 3BF Greek_pi 3C0 Greek_rho 3C1 Greek_finalsmallsigma
    3C2 Greek_sigma 3C3 Greek_tau 3C4 Greek_upsilon 3C5 Greek_phi 3C6 Greek_chi 3C7 Greek_psi 3C8
    Greek_omega 3C9 Greek_iotadieresis 3CA Greek_upsilondieresis 3CB Greek_omicronaccent 3CC
    Greek_upsilonaccent 3CD Greek_omegaaccent 3CE Cyrillic_IO 401 Serbian_DJE 402 Macedonia_GJE
    403 Ukrainian_IE 404 Ukranian_JE 404 Macedonia_DSE 405 Ukrainian_I 406 Ukranian_I 406
    Ukrainian_YI 407 Ukranian_YI 407 Cyrillic_JE 408 Serbian_JE 408 Cyrillic_LJE 409 Serbian_LJE
    409 Cyrillic_NJE 40A Serbian_NJE 40A Serbian_TSHE 40B Macedonia_KJE 40C Byelorussian_SHORTU
    40E Cyrillic_DZHE 40F Serbian_DZE 40F Cyrillic_A 410 Cyrillic_BE 411 Cyrillic_VE 412
    Cyrillic_GHE 413 Cyrillic_DE 414 Cyrillic_IE 415 Cyrillic_ZHE 416 Cyrillic_ZE 417 Cyrillic_I
    418 Cyrillic_SHORTI 419 Cyrillic_KA 41A Cyrillic_EL 41B Cyrillic_EM 41C Cyrillic_EN 41D
    Cyrillic_O 41E Cyrillic_PE 41F Cyrillic_ER 420 Cyrillic_ES 421 Cyrillic_TE 422 Cyrillic_U 423
    Cyrillic_EF 424 Cyrillic_HA 425 Cyrillic_TSE 426 Cyrillic_CHE 427 Cyrillic_SHA 428
    Cyrillic_SHCHA 429 Cyrillic_HARDSIGN 42A Cyrillic_YERU 42B Cyrillic_SOFTSIGN 42C Cyrillic_E
    42D Cyrillic_YU 42E Cyrillic_YA 42F Cyrillic_a 430 Cyrillic_be 431 Cyrillic_ve 432
    Cyrillic_ghe 433 Cyrillic_de 434 Cyrillic_ie 435 Cyrillic_zhe 436 Cyrillic_ze 437 Cyrillic_i
    438 Cyrillic_shorti 439 Cyrillic_ka 43A Cyrillic_el 43B Cyrillic_em 43C Cyrillic_en 43D
    Cyrillic_o 43E Cyrillic_pe 43F Cyrillic_er 440 Cyrillic_es 441 Cyrillic_te 442 Cyrillic_u 443
    Cyrillic_ef 444 Cyrillic_ha 445 Cyrillic_tse 446 Cyrillic_che 447 Cyrillic_sha 448
    Cyrillic_shcha 449 Cyrillic_hardsign 44A Cyrillic_yeru 44B Cyrillic_softsign 44C Cyrillic_e
    44D Cyrillic_yu 44E Cyrillic_ya 44F Cyrillic_io 451 Serbian_dje 452 Macedonia_gje 453
    Ukrainian_ie 454 Ukranian_je 454 Macedonia_dse 455 Ukrainian_i 456 Ukranian_i 456 Ukrainian_yi
    457 Ukranian_yi 457 Cyrillic_je 458 Serbian_je 458 Cyrillic_lje 459 Serbian_lje 459
    Cyrillic_nje 45A Serbian_nje 45A Serbian_tshe 45B Macedonia_kje 45C Byelorussian_shortu 45E
    Cyrillic_dzhe 45F Serbian_dze 45F Ukrainian_GHE_WITH_UPTURN 490 Ukrainian_ghe_with_upturn 491
    Cyrillic_GHE_bar 492 Cyrillic_ghe_bar 493 Cyrillic_ZHE_descender 496 Cyrillic_zhe_descender
    497 Cyrillic_KA_descender 49A Cyrillic_ka_descender 49B Cyrillic_KA_vertstroke 49C
    Cyrillic_ka_vertstroke 49D Cyrillic_EN_descender 4A2 Cyrillic_en_descender 4A3
    Cyrillic_U_straight 4AE Cyrillic_u_straight 4AF Cyrillic_U_straight_bar 4B0
    Cyrillic_u_straight_bar 4B1 Cyrillic_HA_descender 4B2 Cyrillic_ha_descender 4B3
    Cyrillic_CHE_descender 4B6 Cyrillic_che_descender 4B7 Cyrillic_CHE_vertstroke 4B8
    Cyrillic_che_vertstroke 4B9 Cyrillic_SHHA 4BA Cyrillic_shha 4BB Cyrillic_SCHWA 4D8
    Cyrillic_schwa 4D9 Cyrillic_I_macron 4E2 Cyrillic_i_macron 4E3 Cyrillic_O_bar 4E8
    Cyrillic_o_bar 4E9 Cyrillic_U_macron 4EE Cyrillic_u_macron 4EF Armenian_AYB 531 Armenian_BEN
    532 Armenian_GIM 533 Armenian_DA 534 Armenian_YECH 535 Armenian_ZA 536 Armenian_E 537
    Armenian_AT 538 Armenian_TO 539 Armenian_ZHE 53A Armenian_INI 53B Armenian_LYUN 53C
    Armenian_KHE 53D Armenian_TSA 53E Armenian_KEN 53F Armenian_HO 540 Armenian_DZA 541
    Armenian_GHAT 542 Armenian_TCHE 543 Armenian_MEN 544 Armenian_HI 545 Armenian_NU 546
    Armenian_SHA 547 Armenian_VO 548 Armenian_CHA 549 Armenian_PE 54A Armenian_JE 54B Armenian_RA
    54C Armenian_SE 54D Armenian_VEV 54E Armenian_TYUN 54F Armenian_RE 550 Armenian_TSO 551
    Armenian_VYUN 552 Armenian_PYUR 553 Armenian_KE 554 Armenian_O 555 Armenian_FE 556
    Armenian_apostrophe 55A Armenian_accent 55B Armenian_shesht 55B Armenian_amanak 55C
    Armenian_exclam 55C Armenian_but 55D Armenian_separation_mark 55D Armenian_paruyk 55E
    Armenian_question 55E Armenian_ayb 561 Armenian_ben 562 Armenian_gim 563 Armenian_da 564
    Armenian_yech 565 Armenian_za 566 Armenian_e 567 Armenian_at 568 Armenian_to 569 Armenian_zhe
    56A Armenian_ini 56B Armenian_lyun 56C Armenian_khe 56D Armenian_tsa 56E Armenian_ken 56F
    Armenian_ho 570 Armenian_dza 571 Armenian_ghat 572 Armenian_tche 573 Armenian_men 574
    Armenian_hi 575 Armenian_nu 576 Armenian_sha 577 Armenian_vo 578 Armenian_cha 579 Armenian_pe
    57A Armenian_je 57B Armenian_ra 57C Armenian_se 57D Armenian_vev 57E Armenian_tyun 57F
    Armenian_re 580 Armenian_tso 581 Armenian_vyun 582 Armenian_pyur 583 Armenian_ke 584
    Armenian_o 585 Armenian_fe 586 Armenian_ligature_ew 587 Armenian_full_stop 589
    Armenian_verjaket 589 Armenian_hyphen 58A Armenian_yentamna 58A hebrew_aleph 5D0 hebrew_bet
    5D1 hebrew_beth 5D1 hebrew_gimel 5D2 hebrew_gimmel 5D2 hebrew_dalet 5D3 hebrew_daleth 5D3
    hebrew_he 5D4 hebrew_waw 5D5 hebrew_zain 5D6 hebrew_zayin 5D6 hebrew_chet 5D7 hebrew_het 5D7
    hebrew_tet 5D8 hebrew_teth 5D8 hebrew_yod 5D9 hebrew_finalkaph 5DA hebrew_kaph 5DB
    hebrew_lamed 5DC hebrew_finalmem 5DD hebrew_mem 5DE hebrew_finalnun 5DF hebrew_nun 5E0
    hebrew_samech 5E1 hebrew_samekh 5E1 hebrew_ayin 5E2 hebrew_finalpe 5E3 hebrew_pe 5E4
    hebrew_finalzade 5E5 hebrew_finalzadi 5E5 hebrew_zade 5E6 hebrew_zadi 5E6 hebrew_kuf 5E7
    hebrew_qoph 5E7 hebrew_resh 5E8 hebrew_shin 5E9 hebrew_taf 5EA hebrew_taw 5EA Arabic_comma 60C
    Arabic_semicolon 61B Arabic_question_mark 61F Arabic_hamza 621 Arabic_maddaonalef 622
    Arabic_hamzaonalef 623 Arabic_hamzaonwaw 624 Arabic_hamzaunderalef 625 Arabic_hamzaonyeh 626
    Arabic_alef 627 Arabic_beh 628 Arabic_tehmarbuta 629 Arabic_teh 62A Arabic_theh 62B
    Arabic_jeem 62C Arabic_hah 62D Arabic_khah 62E Arabic_dal 62F Arabic_thal 630 Arabic_ra 631
    Arabic_zain 632 Arabic_seen 633 Arabic_sheen 634 Arabic_sad 635 Arabic_dad 636 Arabic_tah 637
    Arabic_zah 638 Arabic_ain 639 Arabic_ghain 63A Arabic_tatweel 640 Arabic_feh 641 Arabic_qaf
    642 Arabic_kaf 643 Arabic_lam 644 Arabic_meem 645 Arabic_noon 646 Arabic_ha 647 Arabic_heh 647
    Arabic_waw 648 Arabic_alefmaksura 649 Arabic_yeh 64A Arabic_fathatan 64B Arabic_dammatan 64C
    Arabic_kasratan 64D Arabic_fatha 64E Arabic_damma 64F Arabic_kasra 650 Arabic_shadda 651
    Arabic_sukun 652 Arabic_madda_above 653 Arabic_hamza_above 654 Arabic_hamza_below 655 Arabic_0
    660 Arabic_1 661 Arabic_2 662 Arabic_3 663 Arabic_4 664 Arabic_5 665 Arabic_6 666 Arabic_7 667
    Arabic_8 668 Arabic_9 669 Arabic_percent 66A Arabic_superscript_alef 670 Arabic_tteh 679
    Arabic_peh 67E Arabic_tcheh 686 Arabic_ddal 688 Arabic_rreh 691 Arabic_jeh 698 Arabic_veh 6A4
    Arabic_keheh 6A9 Arabic_gaf 6AF Arabic_noon_ghunna 6BA Arabic_heh_doachashmee 6BE
    Arabic_heh_goal 6C1 Arabic_farsi_yeh 6CC Farsi_yeh 6CC Arabic_yeh_baree 6D2 Arabic_fullstop
    6D4 Farsi_0 6F0 Farsi_1 6F1 Farsi_2 6F2 Farsi_3 6F3 Farsi_4 6F4 Farsi_5 6F5 Farsi_6 6F6
    Farsi_7 6F7 Farsi_8 6F8 Farsi_9 6F9 Sinh_ng D82 Sinh_h2 D83 Sinh_a D85 Sinh_aa D86 Sinh_ae D87
    Sinh_aee D88 Sinh_i D89 Sinh_ii D8A Sinh_u D8B Sinh_uu D8C Sinh_ri D8D Sinh_rii D8E Sinh_lu
    D8F Sinh_luu D90 Sinh_e D91 Sinh_ee D92 Sinh_ai D93 Sinh_o D94 Sinh_oo D95 Sinh_au D96 Sinh_ka
    D9A Sinh_kha D9B Sinh_ga D9C Sinh_gha D9D Sinh_ng2 D9E Sinh_nga D9F Sinh_ca DA0 Sinh_cha DA1
    Sinh_ja DA2 Sinh_jha DA3 Sinh_nya DA4 Sinh_jnya DA5 Sinh_nja DA6 Sinh_tta DA7 Sinh_ttha DA8
    Sinh_dda DA9 Sinh_ddha DAA Sinh_nna DAB Sinh_ndda DAC Sinh_tha DAD Sinh_thha DAE Sinh_dha DAF
    Sinh_dhha DB0 Sinh_na DB1 Sinh_ndha DB3 Sinh_pa DB4 Sinh_pha DB5 Sinh_ba DB6 Sinh_bha DB7
    Sinh_ma DB8 Sinh_mba DB9 Sinh_ya DBA Sinh_ra DBB Sinh_la DBD Sinh_va DC0 Sinh_sha DC1
    Sinh_ssha DC2 Sinh_sa DC3 Sinh_ha DC4 Sinh_lla DC5 Sinh_fa DC6 Sinh_al DCA Sinh_aa2 DCF
    Sinh_ae2 DD0 Sinh_aee2 DD1 Sinh_i2 DD2 Sinh_ii2 DD3 Sinh_u2 DD4 Sinh_uu2 DD6 Sinh_ru2 DD8
    Sinh_e2 DD9 Sinh_ee2 DDA Sinh_ai2 DDB Sinh_o2 DDC Sinh_oo2 DDD Sinh_au2 DDE Sinh_lu2 DDF
    Sinh_ruu2 DF2 Sinh_luu2 DF3 Sinh_kunddaliya DF4 Thai_kokai E01 Thai_khokhai E02 Thai_khokhuat
    E03 Thai_khokhwai E04 Thai_khokhon E05 Thai_khorakhang E06 Thai_ngongu E07 Thai_chochan E08
    Thai_choching E09 Thai_chochang E0A Thai_soso E0B Thai_chochoe E0C Thai_yoying E0D
    Thai_dochada E0E Thai_topatak E0F Thai_thothan E10 Thai_thonangmontho E11 Thai_thophuthao E12
    Thai_nonen E13 Thai_dodek E14 Thai_totao E15 Thai_thothung E16 Thai_thothahan E17
    Thai_thothong E18 Thai_nonu E19 Thai_bobaimai E1A Thai_popla E1B Thai_phophung E1C Thai_fofa
    E1D Thai_phophan E1E Thai_fofan E1F Thai_phosamphao E20 Thai_moma E21 Thai_yoyak E22
    Thai_rorua E23 Thai_ru E24 Thai_loling E25 Thai_lu E26 Thai_wowaen E27 Thai_sosala E28
    Thai_sorusi E29 Thai_sosua E2A Thai_hohip E2B Thai_lochula E2C Thai_oang E2D Thai_honokhuk E2E
    Thai_paiyannoi E2F Thai_saraa E30 Thai_maihanakat E31 Thai_saraaa E32 Thai_saraam E33
    Thai_sarai E34 Thai_saraii E35 Thai_saraue E36 Thai_sarauee E37 Thai_sarau E38 Thai_sarauu E39
    Thai_phinthu E3A Thai_maihanakat_maitho E3E Thai_baht E3F Thai_sarae E40 Thai_saraae E41
    Thai_sarao E42 Thai_saraaimaimuan E43 Thai_saraaimaimalai E44 Thai_lakkhangyao E45
    Thai_maiyamok E46 Thai_maitaikhu E47 Thai_maiek E48 Thai_maitho E49 Thai_maitri E4A
    Thai_maichattawa E4B Thai_thanthakhat E4C Thai_nikhahit E4D Thai_leksun E50 Thai_leknung E51
    Thai_leksong E52 Thai_leksam E53 Thai_leksi E54 Thai_lekha E55 Thai_lekhok E56 Thai_lekchet
    E57 Thai_lekpaet E58 Thai_lekkao E59 Georgian_an 10D0 Georgian_ban 10D1 Georgian_gan 10D2
    Georgian_don 10D3 Georgian_en 10D4 Georgian_vin 10D5 Georgian_zen 10D6 Georgian_tan 10D7
    Georgian_in 10D8 Georgian_kan 10D9 Georgian_las 10DA Georgian_man 10DB Georgian_nar 10DC
    Georgian_on 10DD Georgian_par 10DE Georgian_zhar 10DF Georgian_rae 10E0 Georgian_san 10E1
    Georgian_tar 10E2 Georgian_un 10E3 Georgian_phar 10E4 Georgian_khar 10E5 Georgian_ghan 10E6
    Georgian_qar 10E7 Georgian_shin 10E8 Georgian_chin 10E9 Georgian_can 10EA Georgian_jil 10EB
    Georgian_cil 10EC Georgian_char 10ED Georgian_xan 10EE Georgian_jhan 10EF Georgian_hae 10F0
    Georgian_he 10F1 Georgian_hie 10F2 Georgian_we 10F3 Georgian_har 10F4 Georgian_hoe 10F5
    Georgian_fi 10F6 Hangul_J_Kiyeog 11A8 Hangul_J_SsangKiyeog 11A9 Hangul_J_KiyeogSios 11AA
    Hangul_J_Nieun 11AB Hangul_J_NieunJieuj 11AC Hangul_J_NieunHieuh 11AD Hangul_J_Dikeud 11AE
    Hangul_J_Rieul 11AF Hangul_J_RieulKiyeog 11B0 Hangul_J_RieulMieum 11B1 Hangul_J_RieulPieub
    11B2 Hangul_J_RieulSios 11B3 Hangul_J_RieulTieut 11B4 Hangul_J_RieulPhieuf 11B5
    Hangul_J_RieulHieuh 11B6 Hangul_J_Mieum 11B7 Hangul_J_Pieub 11B8 Hangul_J_PieubSios 11B9
    Hangul_J_Sios 11BA Hangul_J_SsangSios 11BB Hangul_J_Ieung 11BC Hangul_J_Jieuj 11BD
    Hangul_J_Cieuc 11BE Hangul_J_Khieuq 11BF Hangul_J_Tieut 11C0 Hangul_J_Phieuf 11C1
    Hangul_J_Hieuh 11C2 Hangul_J_PanSios 11EB Hangul_J_KkogjiDalrinIeung 11F0 Hangul_J_YeorinHieuh
    11F9 Babovedot 1E02 babovedot 1E03 Dabovedot 1E0A dabovedot 1E0B Fabovedot 1E1E fabovedot 1E1F
    Lbelowdot 1E36 lbelowdot 1E37 Mabovedot 1E40 mabovedot 1E41 Pabovedot 1E56 pabovedot 1E57
    Sabovedot 1E60 sabovedot 1E61 Tabovedot 1E6A tabovedot 1E6B Wgrave 1E80 wgrave 1E81 Wacute
    1E82 wacute 1E83 Wdiaeresis 1E84 wdiaeresis 1E85 Xabovedot 1E8A xabovedot 1E8B SSHARP 1E9E
    Abelowdot 1EA0 abelowdot 1EA1 Ahook 1EA2 ahook 1EA3 Acircumflexacute 1EA4 acircumflexacute
    1EA5 Acircumflexgrave 1EA6 acircumflexgrave 1EA7 Acircumflexhook 1EA8 acircumflexhook 1EA9
    Acircumflextilde 1EAA acircumflextilde 1EAB Acircumflexbelowdot 1EAC acircumflexbelowdot 1EAD
    Abreveacute 1EAE abreveacute 1EAF Abrevegrave 1EB0 abrevegrave 1EB1 Abrevehook 1EB2 abrevehook
    1EB3 Abrevetilde 1EB4 abrevetilde 1EB5 Abrevebelowdot 1EB6 abrevebelowdot 1EB7 Ebelowdot 1EB8
    ebelowdot 1EB9 Ehook 1EBA ehook 1EBB Etilde 1EBC etilde 1EBD Ecircumflexacute 1EBE
    ecircumflexacute 1EBF Ecircumflexgrave 1EC0 ecircumflexgrave 1EC1 Ecircumflexhook 1EC2
    ecircumflexhook 1EC3 Ecircumflextilde 1EC4 ecircumflextilde 1EC5 Ecircumflexbelowdot 1EC6
    ecircumflexbelowdot 1EC7 Ihook 1EC8 ihook 1EC9 Ibelowdot 1ECA ibelowdot 1ECB Obelowdot 1ECC
    obelowdot 1ECD Ohook 1ECE ohook 1ECF Ocircumflexacute 1ED0 ocircumflexacute 1ED1
    Ocircumflexgrave 1ED2 ocircumflexgrave 1ED3 Ocircumflexhook 1ED4 ocircumflexhook 1ED5
    Ocircumflextilde 1ED6 ocircumflextilde 1ED7 Ocircumflexbelowdot 1ED8 ocircumflexbelowdot 1ED9
    Ohornacute 1EDA ohornacute 1EDB Ohorngrave 1EDC ohorngrave 1EDD Ohornhook 1EDE ohornhook 1EDF
    Ohorntilde 1EE0 ohorntilde 1EE1 Ohornbelowdot 1EE2 ohornbelowdot 1EE3 Ubelowdot 1EE4 ubelowdot
    1EE5 Uhook 1EE6 uhook 1EE7 Uhornacute 1EE8 uhornacute 1EE9 Uhorngrave 1EEA uhorngrave 1EEB
    Uhornhook 1EEC uhornhook 1EED Uhorntilde 1EEE uhorntilde 1EEF Uhornbelowdot 1EF0 uhornbelowdot
    1EF1 Ygrave 1EF2 ygrave 1EF3 Ybelowdot 1EF4 ybelowdot 1EF5 Yhook 1EF6 yhook 1EF7 Ytilde 1EF8
    ytilde 1EF9 enspace 2002 emspace 2003 em3space 2004 em4space 2005 digitspace 2007 punctspace
    2008 thinspace 2009 hairspace 200A figdash 2012 endash 2013 emdash 2014 Greek_horizbar 2015
    hebrew_doublelowline 2017 leftsinglequotemark 2018 rightsinglequotemark 2019
    singlelowquotemark 201A leftdoublequotemark 201C rightdoublequotemark 201D doublelowquotemark
    201E dagger 2020 doubledagger 2021 enfilledcircbullet 2022 doubbaselinedot 2025 ellipsis 2026
    permille 2030 minutes 2032 seconds 2033 leftsingleanglequotemark 2039
    rightsingleanglequotemark 203A overline 203E zerosuperior 2070 foursuperior 2074 fivesuperior
    2075 sixsuperior 2076 sevensuperior 2077 eightsuperior 2078 ninesuperior 2079 zerosubscript
    2080 onesubscript 2081 twosubscript 2082 threesubscript 2083 foursubscript 2084 fivesubscript
    2085 sixsubscript 2086 sevensubscript 2087 eightsubscript 2088 ninesubscript 2089 EcuSign 20A0
    ColonSign 20A1 CruzeiroSign 20A2 FFrancSign 20A3 LiraSign 20A4 MillSign 20A5 NairaSign 20A6
    PesetaSign 20A7 RupeeSign 20A8 Korean_Won 20A9 WonSign 20A9 NewSheqelSign 20AA DongSign 20AB
    EuroSign 20AC careof 2105 numerosign 2116 phonographcopyright 2117 prescription 211E trademark
    2122 onethird 2153 twothirds 2154 onefifth 2155 twofifths 2156 threefifths 2157 fourfifths
    2158 onesixth 2159 fivesixths 215A oneeighth 215B threeeighths 215C fiveeighths 215D
    seveneighths 215E implies 21D2 ifonlyif 21D4 partdifferential 2202 partialderivative 2202
    emptyset 2205 nabla 2207 elementof 2208 notelementof 2209 containsas 220B jot 2218 radical
    221A squareroot 221A cuberoot 221B fourthroot 221C variation 221D infinity 221E logicaland
    2227 upcaret 2227 downcaret 2228 logicalor 2228 intersection 2229 upshoe 2229 downshoe 222A
    union 222A integral 222B dintegral 222C tintegral 222D therefore 2234 because 2235 approximate
    223C similarequal 2243 notapproxeq 2247 approxeq 2248 notequal 2260 identical 2261
    notidentical 2262 stricteq 2263 lessthanequal 2264 greaterthanequal 2265 includedin 2282
    leftshoe 2282 includes 2283 rightshoe 2283 righttack 22A2 lefttack 22A3 downtack 22A4 uptack
    22A5 upstile 2308 downstile 230A telephonerecorder 2315 topintegral 2320 botintegral 2321
    leftanglebracket 2329 rightanglebracket 232A quad 2395 topleftparens 239B botleftparens 239D
    toprightparens 239E botrightparens 23A0 topleftsqbracket 23A1 botleftsqbracket 23A3
    toprightsqbracket 23A4 botrightsqbracket 23A6 leftmiddlecurlybrace 23A8 rightmiddlecurlybrace
    23AC leftradical 23B7 horizlinescan1 23BA horizlinescan3 23BB horizlinescan7 23BC
    horizlinescan9 23BD ht 2409 lf 240A vt 240B ff 240C cr 240D signifblank 2423 nl 2424
    horizconnector 2500 horizlinescan5 2500 vertbar 2502 vertconnector 2502 topleftradical 250C
    upleftcorner 250C uprightcorner 2510 lowleftcorner 2514 lowrightcorner 2518 leftt 251C rightt
    2524 topt 252C bott 2534 crossinglines 253C checkerboard 2592 enfilledsqbullet 25AA
    enopensquarebullet 25AB filledrectbullet 25AC openrectbullet 25AD emfilledrect 25AE
    emopenrectangle 25AF filledtribulletup 25B2 opentribulletup 25B3 filledrighttribullet 25B6
    rightopentriangle 25B7 filledtribulletdown 25BC opentribulletdown 25BD filledlefttribullet
    25C0 leftopentriangle 25C1 soliddiamond 25C6 circle 25CB emopencircle 25CB emfilledcircle 25CF
    enopencircbullet 25E6 openstar 2606 telephone 260E signaturemark 2613 leftpointer 261C
    rightpointer 261E femalesymbol 2640 malesymbol 2642 club 2663 heart 2665 diamond 2666
    musicalflat 266D musicalsharp 266F checkmark 2713 ballotcross 2717 latincross 271D
    maltesecross 2720 braille_blank 2800 braille_dots_1 2801 braille_dots_2 2802 braille_dots_12
    2803 braille_dots_3 2804 braille_dots_13 2805 braille_dots_23 2806 braille_dots_123 2807
    braille_dots_4 2808 braille_dots_14 2809 braille_dots_24 280A braille_dots_124 280B
    braille_dots_34 280C braille_dots_134 280D braille_dots_234 280E braille_dots_1234 280F
    braille_dots_5 2810 braille_dots_15 2811 braille_dots_25 2812 braille_dots_125 2813
    braille_dots_35 2814 braille_dots_135 2815 braille_dots_235 2816 braille_dots_1235 2817
    braille_dots_45 2818 braille_dots_145 2819 braille_dots_245 281A braille_dots_1245 281B
    braille_dots_345 281C braille_dots_1345 281D braille_dots_2345 281E braille_dots_12345 281F
    braille_dots_6 2820 braille_dots_16 2821 braille_dots_26 2822 braille_dots_126 2823
    braille_dots_36 2824 braille_dots_136 2825 braille_dots_236 2826 braille_dots_1236 2827
    braille_dots_46 2828 braille_dots_146 2829 braille_dots_246 282A braille_dots_1246 282B
    braille_dots_346 282C braille_dots_1346 282D braille_dots_2346 282E braille_dots_12346 282F
    braille_dots_56 2830 braille_dots_156 2831 braille_dots_256 2832 braille_dots_1256 2833
    braille_dots_356 2834 braille_dots_1356 2835 braille_dots_2356 2836 braille_dots_12356 2837
    braille_dots_456 2838 braille_dots_1456 2839 braille_dots_2456 283A braille_dots_12456 283B
    braille_dots_3456 283C braille_dots_13456 283D braille_dots_23456 283E braille_dots_123456
    283F braille_dots_7 2840 braille_dots_17 2841 braille_dots_27 2842 braille_dots_127 2843
    braille_dots_37 2844 braille_dots_137 2845 braille_dots_237 2846 braille_dots_1237 2847
    braille_dots_47 2848 braille_dots_147 2849 braille_dots_247 284A braille_dots_1247 284B
    braille_dots_347 284C braille_dots_1347 284D braille_dots_2347 284E braille_dots_12347 284F
    braille_dots_57 2850 braille_dots_157 2851 braille_dots_257 2852 braille_dots_1257 2853
    braille_dots_357 2854 braille_dots_1357 2855 braille_dots_2357 2856 braille_dots_12357 2857
    braille_dots_457 2858 braille_dots_1457 2859 braille_dots_2457 285A braille_dots_12457 285B
    braille_dots_3457 285C braille_dots_13457 285D braille_dots_23457 285E braille_dots_123457
    285F braille_dots_67 2860 braille_dots_167 2861 braille_dots_267 2862 braille_dots_1267 2863
    braille_dots_367 2864 braille_dots_1367 2865 braille_dots_2367 2866 braille_dots_12367 2867
    braille_dots_467 2868 braille_dots_1467 2869 braille_dots_2467 286A braille_dots_12467 286B
    braille_dots_3467 286C braille_dots_13467 286D braille_dots_23467 286E braille_dots_123467
    286F braille_dots_567 2870 braille_dots_1567 2871 braille_dots_2567 2872 braille_dots_12567
    2873 braille_dots_3567 2874 braille_dots_13567 2875 braille_dots_23567 2876
    braille_dots_123567 2877 braille_dots_4567 2878 braille_dots_14567 2879 braille_dots_24567
    287A braille_dots_124567 287B braille_dots_34567 287C braille_dots_134567 287D
    braille_dots_234567 287E braille_dots_1234567 287F braille_dots_8 2880 braille_dots_18 2881
    braille_dots_28 2882 braille_dots_128 2883 braille_dots_38 2884 braille_dots_138 2885
    braille_dots_238 2886 braille_dots_1238 2887 braille_dots_48 2888 braille_dots_148 2889
    braille_dots_248 288A braille_dots_1248 288B braille_dots_348 288C braille_dots_1348 288D
    braille_dots_2348 288E braille_dots_12348 288F braille_dots_58 2890 braille_dots_158 2891
    braille_dots_258 2892 braille_dots_1258 2893 braille_dots_358 2894 braille_dots_1358 2895
    braille_dots_2358 2896 braille_dots_12358 2897 braille_dots_458 2898 braille_dots_1458 2899
    braille_dots_2458 289A braille_dots_12458 289B braille_dots_3458 289C braille_dots_13458 289D
    braille_dots_23458 289E braille_dots_123458 289F braille_dots_68 28A0 braille_dots_168 28A1
    braille_dots_268 28A2 braille_dots_1268 28A3 braille_dots_368 28A4 braille_dots_1368 28A5
    braille_dots_2368 28A6 braille_dots_12368 28A7 braille_dots_468 28A8 braille_dots_1468 28A9
    braille_dots_2468 28AA braille_dots_12468 28AB braille_dots_3468 28AC braille_dots_13468 28AD
    braille_dots_23468 28AE braille_dots_123468 28AF braille_dots_568 28B0 braille_dots_1568 28B1
    braille_dots_2568 28B2 braille_dots_12568 28B3 braille_dots_3568 28B4 braille_dots_13568 28B5
    braille_dots_23568 28B6 braille_dots_123568 28B7 braille_dots_4568 28B8 braille_dots_14568
    28B9 braille_dots_24568 28BA braille_dots_124568 28BB braille_dots_34568 28BC
    braille_dots_134568 28BD braille_dots_234568 28BE braille_dots_1234568 28BF braille_dots_78
    28C0 braille_dots_178 28C1 braille_dots_278 28C2 braille_dots_1278 28C3 braille_dots_378 28C4
    braille_dots_1378 28C5 braille_dots_2378 28C6 braille_dots_12378 28C7 braille_dots_478 28C8
    braille_dots_1478 28C9 braille_dots_2478 28CA braille_dots_12478 28CB braille_dots_3478 28CC
    braille_dots_13478 28CD braille_dots_23478 28CE braille_dots_123478 28CF braille_dots_578 28D0
    braille_dots_1578 28D1 braille_dots_2578 28D2 braille_dots_12578 28D3 braille_dots_3578 28D4
    braille_dots_13578 28D5 braille_dots_23578 28D6 braille_dots_123578 28D7 braille_dots_4578
    28D8 braille_dots_14578 28D9 braille_dots_24578 28DA braille_dots_124578 28DB
    braille_dots_34578 28DC braille_dots_134578 28DD braille_dots_234578 28DE braille_dots_1234578
    28DF braille_dots_678 28E0 braille_dots_1678 28E1 braille_dots_2678 28E2 braille_dots_12678
    28E3 braille_dots_3678 28E4 braille_dots_13678 28E5 braille_dots_23678 28E6
    braille_dots_123678 28E7 braille_dots_4678 28E8 braille_dots_14678 28E9 braille_dots_24678
    28EA braille_dots_124678 28EB braille_dots_34678 28EC braille_dots_134678 28ED
    braille_dots_234678 28EE braille_dots_1234678 28EF braille_dots_5678 28F0 braille_dots_15678
    28F1 braille_dots_25678 28F2 braille_dots_125678 28F3 braille_dots_35678 28F4
    braille_dots_135678 28F5 braille_dots_235678 28F6 braille_dots_1235678 28F7 braille_dots_45678
    28F8 braille_dots_145678 28F9 braille_dots_245678 28FA braille_dots_1245678 28FB
    braille_dots_345678 28FC braille_dots_1345678 28FD braille_dots_2345678 28FE
    braille_dots_12345678 28FF kana_comma 3001 kana_fullstop 3002 kana_openingbracket 300C
    kana_closingbracket 300D voicedsound 309B semivoicedsound 309C kana_a 30A1 kana_A 30A2 kana_i
    30A3 kana_I 30A4 kana_u 30A5 kana_U 30A6 kana_e 30A7 kana_E 30A8 kana_o 30A9 kana_O 30AA
    kana_KA 30AB kana_KI 30AD kana_KU 30AF kana_KE 30B1 kana_KO 30B3 kana_SA 30B5 kana_SHI 30B7
    kana_SU 30B9 kana_SE 30BB kana_SO 30BD kana_TA 30BF kana_CHI 30C1 kana_TI 30C1 kana_tsu 30C3
    kana_tu 30C3 kana_TSU 30C4 kana_TU 30C4 kana_TE 30C6 kana_TO 30C8 kana_NA 30CA kana_NI 30CB
    kana_NU 30CC kana_NE 30CD kana_NO 30CE kana_HA 30CF kana_HI 30D2 kana_FU 30D5 kana_HU 30D5
    kana_HE 30D8 kana_HO 30DB kana_MA 30DE kana_MI 30DF kana_MU 30E0 kana_ME 30E1 kana_MO 30E2
    kana_ya 30E3 kana_YA 30E4 kana_yu 30E5 kana_YU 30E6 kana_yo 30E7 kana_YO 30E8 kana_RA 30E9
    kana_RI 30EA kana_RU 30EB kana_RE 30EC kana_RO 30ED kana_WA 30EF kana_WO 30F2 kana_N 30F3
    kana_conjunctive 30FB kana_middledot 30FB prolongedsound 30FC Hangul_Kiyeog 3131
    Hangul_SsangKiyeog 3132 Hangul_KiyeogSios 3133 Hangul_Nieun 3134 Hangul_NieunJieuj 3135
    Hangul_NieunHieuh 3136 Hangul_Dikeud 3137 Hangul_SsangDikeud 3138 Hangul_Rieul 3139
    Hangul_RieulKiyeog 313A Hangul_RieulMieum 313B Hangul_RieulPieub 313C Hangul_RieulSios 313D
    Hangul_RieulTieut 313E Hangul_RieulPhieuf 313F Hangul_RieulHieuh 3140 Hangul_Mieum 3141
    Hangul_Pieub 3142 Hangul_SsangPieub 3143 Hangul_PieubSios 3144 Hangul_Sios 3145
    Hangul_SsangSios 3146 Hangul_Ieung 3147 Hangul_Jieuj 3148 Hangul_SsangJieuj 3149 Hangul_Cieuc
    314A Hangul_Khieuq 314B Hangul_Tieut 314C Hangul_Phieuf 314D Hangul_Hieuh 314E Hangul_A 314F
    Hangul_AE 3150 Hangul_YA 3151 Hangul_YAE 3152 Hangul_EO 3153 Hangul_E 3154 Hangul_YEO 3155
    Hangul_YE 3156 Hangul_O 3157 Hangul_WA 3158 Hangul_WAE 3159 Hangul_OE 315A Hangul_YO 315B
    Hangul_U 315C Hangul_WEO 315D Hangul_WE 315E Hangul_WI 315F Hangul_YU 3160 Hangul_EU 3161
    Hangul_YI 3162 Hangul_I 3163 Hangul_RieulYeorinHieuh 316D Hangul_SunkyeongeumMieum 3171
    Hangul_SunkyeongeumPieub 3178 Hangul_PanSios 317F Hangul_KkogjiDalrinIeung 3181
    Hangul_SunkyeongeumPhieuf 3184 Hangul_YeorinHieuh 3186 Hangul_AraeA 318D Hangul_AraeAE 318E
    """
}
