// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// How people say when. Each phrase is read on Monday 28 December 2026 at 15:20, 8:30 and 23:30.
enum ReminderPhraseTests {
    /// Phrase, title, then what each of the three times gives; one answer stands for all three.
    /// "Tue 29" is a day without a time and "-" is no date.
    private static let table: [(typed: String, title: String, afternoon: String, morning: String, night: String)] = [
        ("call mom tonight", "call mom", "Mon 28 20:00", "Mon 28 20:00", "Tue 29 00:00"),
        ("call mom tonight at 8", "call mom", "Mon 28 20:00", "", ""),
        ("call mom tonight at 9", "call mom", "Mon 28 21:00", "", ""),
        ("call mom tonight at 10:30", "call mom", "Mon 28 22:30", "", ""),
        ("call mom at 7:30 tonight", "call mom", "Mon 28 19:30", "", ""),
        ("call mom tonight at midnight", "call mom", "Tue 29 00:00", "", ""),
        ("call mom tonight at 12", "call mom", "Tue 29 00:00", "", ""),
        ("call mom tonight at 1", "call mom", "Tue 29 01:00", "", ""),
        ("call mom tonight at 1am", "call mom", "Tue 29 01:00", "", ""),
        ("call mom tonight 8-10", "call mom", "Mon 28 20:00", "", ""),
        ("call mom tonight at 7pm", "call mom", "Mon 28 19:00", "", ""),
        ("call mom today at 9", "call mom", "Mon 28 21:00", "Mon 28 09:00", "Mon 28 21:00"),
        ("call mom today at 9am", "call mom", "Mon 28 09:00", "", ""),
        ("call mom today at 5:30", "call mom", "Mon 28 17:30", "", ""),
        ("call mom today at noon", "call mom", "Mon 28 12:00", "", ""),
        ("call mom today at midnight", "call mom", "Tue 29 00:00", "", ""),
        ("call mom tomorrow morning at 8", "call mom", "Tue 29 08:00", "", ""),
        ("call mom tomorrow morning at 8am", "call mom", "Tue 29 08:00", "", ""),
        ("call mom tomorrow morning at 6", "call mom", "Tue 29 06:00", "", ""),
        ("call mom tomorrow evening at 7pm", "call mom", "Tue 29 19:00", "", ""),
        ("call mom tomorrow evening", "call mom", "Tue 29 18:00", "", ""),
        ("call mom friday morning at 10", "call mom", "Fri 01 10:00", "", ""),
        ("call mom friday evening 7-9", "call mom", "Fri 01 19:00", "", ""),
        ("call mom this afternoon at 4", "call mom", "Mon 28 16:00", "", ""),
        ("call mom this afternoon at 2", "call mom", "Mon 28 14:00", "", ""),
        ("call mom this afternoon", "call mom", "Mon 28 16:00", "Mon 28 14:00", "Mon 28 14:00"),
        ("call mom this evening", "call mom", "Mon 28 18:00", "Mon 28 18:00", "Tue 29 00:00"),
        ("call mom this evening at 8", "call mom", "Mon 28 20:00", "", ""),
        ("call mom this morning", "call mom", "Mon 28 09:00", "", ""),
        ("call mom at 8 in the morning", "call mom", "Tue 29 08:00", "", ""),
        ("call mom in the morning", "call mom", "Tue 29 09:00", "Mon 28 09:00", "Tue 29 09:00"),
        ("in the morning to call mom", "call mom", "Tue 29 09:00", "Mon 28 09:00", "Tue 29 09:00"),
        ("call mom tomorrow night", "call mom", "Tue 29 20:00", "", ""),
        ("call mom tomorrow night at 8", "call mom", "Tue 29 20:00", "", ""),
        ("call mom friday night at midnight", "call mom", "Sat 02 00:00", "", ""),
        ("call mom at 8 at night", "call mom", "Mon 28 20:00", "Mon 28 20:00", "Tue 29 20:00"),
        ("call mom at 5", "call mom", "Mon 28 17:00", "Mon 28 17:00", "Tue 29 05:00"),
        ("call mom at 5:30", "call mom", "Mon 28 17:30", "Mon 28 17:30", "Tue 29 05:30"),
        ("call mom at 3:15", "call mom", "Tue 29 15:15", "Mon 28 15:15", "Tue 29 15:15"),
        ("wake up at 6:30", "wake up", "Tue 29 06:30", "", ""),
        ("wake up at 11", "wake up", "Tue 29 11:00", "Mon 28 11:00", "Tue 29 11:00"),
        ("back up photos next week", "back up photos", "Mon 04", "", ""),
        ("monday next week call mom", "call mom", "Mon 04", "", ""),
        ("call mom next week on thursday", "call mom", "Thu 07", "", ""),
        ("study next week's notes tomorrow", "study next week's notes", "Tue 29", "", ""),
        ("clean garage this weekend at 10", "clean garage", "Sat 02 10:00", "", ""),
        ("move the car before 8am", "move the car", "Tue 29 08:00", "", ""),
        ("Call Mom, tomorrow, 5pm", "Call Mom", "Tue 29 17:00", "", ""),
        ("call mom at 9", "call mom", "Mon 28 21:00", "Mon 28 09:00", "Tue 29 09:00"),
        ("call mom at 9:15", "call mom", "Mon 28 21:15", "Mon 28 09:15", "Tue 29 09:15"),
        ("call mom at 05:30", "call mom", "Tue 29 05:30", "", ""),
        ("call mom at 17:30", "call mom", "Mon 28 17:30", "Mon 28 17:30", "Tue 29 17:30"),
        ("call mom at 12", "call mom", "Tue 29 12:00", "Mon 28 12:00", "Tue 29 12:00"),
        ("call mom at noon", "call mom", "Tue 29 12:00", "Mon 28 12:00", "Tue 29 12:00"),
        ("call mom at 12 noon", "call mom", "Tue 29 12:00", "Mon 28 12:00", "Tue 29 12:00"),
        ("call mom at midnight", "call mom", "Tue 29 00:00", "", ""),
        ("call mom at 3", "call mom", "Tue 29 15:00", "Mon 28 15:00", "Tue 29 15:00"),
        ("call mom at 8 o'clock", "call mom", "Mon 28 20:00", "Mon 28 20:00", "Tue 29 08:00"),
        ("call mom tomorrow at 6:30", "call mom", "Tue 29 06:30", "", ""),
        ("call mom tomorrow at 5", "call mom", "Tue 29 17:00", "", ""),
        ("call mom at 5 p.m.", "call mom", "Mon 28 17:00", "Mon 28 17:00", "Tue 29 17:00"),
        ("call mom 9 a.m. tomorrow", "call mom", "Tue 29 09:00", "", ""),
        ("call mom in an hour", "call mom", "Mon 28 16:20", "Mon 28 09:30", "Tue 29 00:30"),
        ("call mom in an hour and a half", "call mom", "Mon 28 16:50", "Mon 28 10:00", "Tue 29 01:00"),
        ("call mom in two hours", "call mom", "Mon 28 17:20", "Mon 28 10:30", "Tue 29 01:30"),
        ("call mom in ten minutes", "call mom", "Mon 28 15:30", "Mon 28 08:40", "Mon 28 23:40"),
        ("in ten minutes to call mom", "call mom", "Mon 28 15:30", "Mon 28 08:40", "Mon 28 23:40"),
        ("call mom in 1h30m", "call mom", "Mon 28 16:50", "Mon 28 10:00", "Tue 29 01:00"),
        ("call mom in 2 and a half hours", "call mom", "Mon 28 17:50", "Mon 28 11:00", "Tue 29 02:00"),
        ("call mom in half hour", "call mom", "Mon 28 15:50", "Mon 28 09:00", "Tue 29 00:00"),
        ("call mom in half an hour", "call mom", "Mon 28 15:50", "Mon 28 09:00", "Tue 29 00:00"),
        ("call mom in 1 hour and 5 min", "call mom", "Mon 28 16:25", "Mon 28 09:35", "Tue 29 00:35"),
        ("call mom in 5 min 30 sec", "call mom", "Mon 28 15:25", "Mon 28 08:35", "Mon 28 23:35"),
        ("call mom in 30 seconds", "call mom", "Mon 28 15:20", "Mon 28 08:30", "Mon 28 23:30"),
        ("call mom two hours from now", "call mom", "Mon 28 17:20", "Mon 28 10:30", "Tue 29 01:30"),
        ("call mom in a week", "call mom", "Mon 04", "", ""),
        ("call mom in two weeks", "call mom", "Mon 11", "", ""),
        ("call mom in 3 days at 4", "call mom", "Thu 31 16:00", "", ""),
        ("call mom in a month", "call mom", "Thu 28", "", ""),
        ("call mom day after tomorrow", "call mom", "Wed 30", "", ""),
        ("call mom the day after tomorrow at 5pm", "call mom", "Wed 30 17:00", "", ""),
        ("call mom this friday", "call mom", "Fri 01", "", ""),
        ("submit the form this friday at 5pm", "submit the form", "Fri 01 17:00", "", ""),
        ("submit the form by friday", "submit the form", "Fri 01", "", ""),
        ("call mom next monday at 9", "call mom", "Mon 04 09:00", "", ""),
        ("call mom monday", "call mom", "Mon 28", "", ""),
        ("call mom monday at 9am", "call mom", "Mon 04 09:00", "Mon 28 09:00", "Mon 04 09:00"),
        ("call mom monday at 5pm", "call mom", "Mon 28 17:00", "Mon 28 17:00", "Mon 04 17:00"),
        ("take the trash out every monday", "take the trash out every monday", "Mon 28", "", ""),
        ("take the trash out every monday at 7pm", "take the trash out every monday", "Mon 28 19:00", "Mon 28 19:00", "Mon 04 19:00"),
        ("take pills every morning", "take pills every morning", "Tue 29 09:00", "Mon 28 09:00", "Tue 29 09:00"),
        ("take pills every morning at 8", "take pills every morning", "Tue 29 08:00", "", ""),
        ("take pills every night at 9", "take pills every night", "Mon 28 21:00", "Mon 28 21:00", "Tue 29 21:00"),
        ("take pills every day at 9", "take pills every day", "Mon 28 21:00", "Mon 28 09:00", "Tue 29 09:00"),
        ("take evening meds at 8", "take evening meds", "Mon 28 20:00", "Mon 28 20:00", "Tue 29 20:00"),
        ("buy evening dress at 5pm", "buy evening dress", "Mon 28 17:00", "Mon 28 17:00", "Tue 29 17:00"),
        ("buy evening dress", "buy dress", "Mon 28 18:00", "Mon 28 18:00", "Tue 29 18:00"),
        ("watch the tonight show", "watch the tonight show", "-", "", ""),
        ("read morning brew", "read brew", "Tue 29 09:00", "Mon 28 09:00", "Tue 29 09:00"),
        ("read chapters 3-5", "read chapters 3-5", "-", "", ""),
        ("do problems 1-9 tue", "do problems 1-9", "Tue 29", "", ""),
        ("pages 10 to 20 friday", "pages 10 to 20", "Fri 01", "", ""),
        ("ch 4-6 homework wed", "ch 4-6 homework", "Wed 30", "", ""),
        ("gym 5-6 fri", "gym 5-6", "Fri 01", "", ""),
        ("gym from 5-6 fri", "gym", "Fri 01 17:00", "", ""),
        ("gym at 5-6pm fri", "gym", "Fri 01 17:00", "", ""),
        ("gym 5pm-6pm", "gym", "Mon 28 17:00", "Mon 28 17:00", "Tue 29 17:00"),
        ("take 1 a day", "take 1 a day", "-", "", ""),
        ("buy 1/2 gallon of milk", "buy 1/2 gallon of milk", "-", "", ""),
        ("pay 3/4 of the bill", "pay 3/4 of the bill", "-", "", ""),
        ("pay rent 1/2", "pay rent", "Sat 02", "", ""),
        ("study for the SAT", "study for the SAT", "-", "", ""),
        ("study for the sat", "study for the sat", "-", "", ""),
        ("sign up for SAT", "sign up for SAT", "-", "", ""),
        ("SAT prep on sunday", "SAT prep", "Sun 03", "", ""),
        ("study for the SAT on saturday at 9am", "study for the SAT", "Sat 02 09:00", "", ""),
        ("register for sat test", "register for sat test", "-", "", ""),
        ("call mom SAT at 5pm", "call mom", "Sat 02 17:00", "", ""),
        ("call mom sat about the trip", "call mom about the trip", "Sat 02", "", ""),
        ("print friday's quiz", "print friday's quiz", "-", "", ""),
        ("review tomorrow's slides tonight", "review tomorrow's slides", "Mon 28 20:00", "Mon 28 20:00", "Tue 29 00:00"),
        ("movie night friday", "movie night", "Fri 01", "", ""),
        ("renew passport 12/5", "renew passport", "Sun 05", "", ""),
        ("flight 2027-01-04 07:15", "flight", "Mon 04 07:15", "", ""),
        ("flight 2026-12-20 07:15", "flight", "Sun 20 07:15", "", ""),
        ("dinner dec 31 7:30pm", "dinner", "Thu 31 19:30", "", ""),
        ("email sam@example.com tomorrow at noon", "email sam@example.com", "Tue 29 12:00", "", ""),
    ]

    /// Written down before the reader could answer them: Monday at 15:20 only.
    private static let more: [(typed: String, title: String, when: String)] = [
        ("in an hour to call mom today", "call mom", "Mon 28 16:20"),
        ("in 10 minutes to leave for the 4pm meeting", "leave for the 4pm meeting", "Mon 28 15:30"),
        ("in 20 minutes to prep for tomorrow", "prep for tomorrow", "Mon 28 15:40"),
        ("in 15 minutes to join the noon call", "join the noon call", "Mon 28 15:35"),
        ("in 20 minutes to take the trash out tonight", "take the trash out tonight", "Mon 28 15:40"),
        ("run a mile in 10 minutes tomorrow", "run a mile in 10 minutes", "Tue 29"),
        ("finish the quiz in 20 minutes on friday at 3pm", "finish the quiz in 20 minutes", "Fri 01 15:00"),
        ("call mom tomorrow at 1:15", "call mom", "Tue 29 13:15"),
        ("dentist friday at 3:15", "dentist", "Fri 01 15:15"),
        ("dentist jan 5 at 2:30", "dentist", "Tue 05 14:30"),
        ("pick up kids tomorrow at 3", "pick up kids", "Tue 29 15:00"),
        ("call mom monday at 5:30", "call mom", "Mon 28 17:30"),
        ("wake up tomorrow at 7", "wake up", "Tue 29 07:00"),
        ("call mom tomorrow at 7:30", "call mom", "Tue 29 07:30"),
        ("dinner friday at 7", "dinner", "Fri 01 19:00"),
        ("send morning notes at 4", "send morning notes", "Mon 28 16:00"),
        ("send morning notes at 12", "send morning notes", "Tue 29 12:00"),
        ("reply to morning email at 2", "reply to morning email", "Tue 29 14:00"),
        ("email morning team tomorrow at 2", "email morning team", "Tue 29 14:00"),
        ("return evening dress friday at 10", "return evening dress", "Fri 01 10:00"),
        ("book friday evening table tomorrow at 10", "book friday evening table", "Tue 29 10:00"),
        ("take evening meds at 10", "take evening meds", "Mon 28 22:00"),
        ("leave at quarter to 5pm", "leave", "Mon 28 16:45"),
        ("leave at half past 5pm", "leave", "Mon 28 17:30"),
        ("leave an hour before 5pm", "leave", "Mon 28 16:00"),
        ("call mom a week from friday", "call mom", "Fri 08"),
        ("renew id a week from today", "renew id", "Mon 04"),
        ("call mom two weeks from tomorrow", "call mom", "Tue 12"),
        ("call mom at quarter to 5", "call mom", "Mon 28 16:45"),
        ("call mom at a quarter to 5", "call mom", "Mon 28 16:45"),
        ("call mom at half past five", "call mom", "Mon 28 17:30"),
        ("work from 5pm", "work", "Mon 28 17:00"),
        ("pay rent on the 31st at 9am", "pay rent", "Thu 31 09:00"),
        ("pay rent on the 3rd", "pay rent", "Sun 03"),
        ("pay rent by the 1st", "pay rent", "Fri 01"),
        ("call mom the 5th of january", "call mom", "Tue 05"),
        ("submit taxes april 15 2028", "submit taxes", "Sat 15"),
        ("dentist on the 5th at 2pm", "dentist", "Tue 05 14:00"),
        ("meet sam on the 3rd floor at 5pm", "meet sam on the 3rd floor", "Mon 28 17:00"),
        ("win on the 2nd try", "win on the 2nd try", "-"),
        ("submit 2nd draft at 5pm", "submit 2nd draft", "Mon 28 17:00"),
        ("3rd floor meeting at 5pm", "3rd floor meeting", "Mon 28 17:00"),
        ("call mom at 5 about the 7:30 movie", "call mom about the 7:30 movie", "Mon 28 17:00"),
        ("water plants 9am-noon saturday", "water plants", "Sat 02 09:00"),
        ("volunteer 9-noon saturday", "volunteer", "Sat 02 09:00"),
        ("send tuesday report on wednesday at 10am", "send tuesday report", "Wed 30 10:00"),
        ("send tuesday report wednesday", "send tuesday report", "Wed 30"),
        ("prep monday meeting on sunday", "prep monday meeting", "Sun 03"),
        ("see dr. sun friday at 2pm", "see dr. sun", "Fri 01 14:00"),
        ("put on sun cream at 4pm", "put on sun cream", "Mon 28 16:00"),
        ("gym wed with sam", "gym with sam", "Wed 30"),
        ("call mom sun about lunch", "call mom about lunch", "Sun 03"),
        ("take 1/2 pill at 9pm", "take 1/2 pill", "Mon 28 21:00"),
        ("take 1/2 tablet at 9pm", "take 1/2 tablet", "Mon 28 21:00"),
        ("buy 1/2 dozen eggs", "buy 1/2 dozen eggs", "-"),
        ("swallow 1/2 pill at 9pm", "swallow 1/2 pill", "Mon 28 21:00"),
        ("volunteer 9-noon", "volunteer", "Tue 29 09:00"),
        ("dentist 1/2 with mom", "dentist with mom", "Sat 02"),
        ("1/2 call mom", "call mom", "Sat 02"),
        ("drop keys at apt 4a", "drop keys at apt 4a", "-"),
        ("exam room 5a friday 9am", "exam room 5a", "Fri 01 09:00"),
        ("look at 3 apartments tomorrow", "look at 3 apartments", "Tue 29"),
        ("gym 6p", "gym", "Mon 28 18:00"),
        ("tomorrow at 3 pick up kids", "pick up kids", "Tue 29 15:00"),
        ("at 5 call mom", "call mom", "Mon 28 17:00"),
        ("call mom at 5.30pm", "call mom", "Mon 28 17:30"),
        ("call mom 9.30am friday", "call mom", "Fri 01 09:30"),
        ("call mom at 17.30", "call mom", "Mon 28 17:30"),
        ("call mom tomorrow at 9.15", "call mom", "Tue 29 09:15"),
        ("gym 9.30-10.30am", "gym", "Tue 29 09:30"),
        ("leave for the 4pm meeting in 10 minutes", "leave for the 4pm meeting", "Mon 28 15:30"),
        ("call mom today in 20 minutes", "call mom", "Mon 28 15:40"),
        ("take evening meds in 20 minutes", "take evening meds", "Mon 28 15:40"),
        ("call mom two hours from now about friday", "call mom about friday", "Mon 28 17:20"),
        ("bake bread in 2 hours on sunday", "bake bread in 2 hours", "Sun 03"),
        ("pay rent on the 31st", "pay rent", "Thu 31"),
        ("pay rent on the 30th at 5pm", "pay rent", "Wed 30 17:00"),
        ("pay rent on the 28th at 9am", "pay rent", "Thu 28 09:00"),
        ("pay rent on the 28th at 6pm", "pay rent", "Mon 28 18:00"),
        ("the 5th at 2pm dentist", "dentist", "Tue 05 14:00"),
        ("dentist friday the 8th at 9am", "dentist", "Fri 08 09:00"),
        ("dentist thursday dec 31 at 9am", "dentist", "Thu 31 09:00"),
        ("dentist dec 31 thursday", "dentist", "Thu 31"),
        ("party dec 31 at 11pm", "party", "Thu 31 23:00"),
        ("toast at midnight dec 31", "toast", "Thu 31 00:00"),
        ("renew lease january 31", "renew lease", "Sun 31"),
        ("submit form jan 1, 2028 at noon", "submit form", "Sat 01 12:00"),
        ("file taxes the 15th of april", "file taxes", "Thu 15"),
        ("pay bill on 5 january", "pay bill", "Tue 05"),
        ("pay bill 3rd of jan at 8pm", "pay bill", "Sun 03 20:00"),
        ("order for the 3rd time tomorrow", "order for the 3rd time", "Tue 29"),
        ("walk on 5th avenue at 6pm", "walk on 5th avenue", "Mon 28 18:00"),
        ("call mom tomorrow about friday", "call mom about friday", "Tue 29"),
        ("prep for friday tomorrow", "prep for friday", "Tue 29"),
        ("print the tuesday agenda tonight", "print the tuesday agenda", "Mon 28 20:00"),
        ("leave at 4 for the 5pm train", "leave for the 5pm train", "Mon 28 16:00"),
        ("prep for the 3pm call at 2:45pm tomorrow", "prep for the 3pm call", "Tue 29 14:45"),
        ("midnight snack at 8pm", "midnight snack", "Mon 28 20:00"),
        ("lunch noon-2pm friday", "lunch", "Fri 01 12:00"),
        ("study 6 till midnight", "study", "Mon 28 18:00"),
        ("pack 2 days before friday", "pack", "Wed 30"),
        ("pack three days before jan 5", "pack", "Sat 02"),
        ("call mom 10 minutes before 5", "call mom", "Mon 28 16:50"),
        ("call mom 30 minutes after noon tomorrow", "call mom", "Tue 29 12:30"),
        ("leave an hour before midnight", "leave", "Mon 28 23:00"),
        ("call mom at ten past 5", "call mom", "Mon 28 17:10"),
        ("call mom tomorrow at quarter past 3", "call mom", "Tue 29 15:15"),
        ("call mom at quarter to 1", "call mom", "Tue 29 12:45"),
        ("pack a few days before friday", "pack a few days before friday", "-"),
        ("donate half to 5 charities", "donate half to 5 charities", "-"),
        ("add 5 minutes to 3 recipes", "add 5 minutes to 3 recipes", "-"),
        ("pay $4.50 to sam", "pay $4.50 to sam", "-"),
        ("sell stock at 9.99", "sell stock at 9.99", "-"),
        ("update app to 17.30", "update app to 17.30", "-"),
        ("buy 2.5 pounds of rice friday", "buy 2.5 pounds of rice", "Fri 01"),
        ("run 3.10 miles at 6.15am", "run 3.10 miles", "Tue 29 06:15"),
        ("meet at gate 5a at 6pm", "meet at gate 5a", "Mon 28 18:00"),
        ("return 12 books tomorrow", "return 12 books", "Tue 29"),
        ("take 2 pills at 9", "take 2 pills", "Mon 28 21:00"),
        ("add 3/4 cup sugar at 5pm", "add 3/4 cup sugar", "Mon 28 17:00"),
        ("watch 60 minutes sunday at 7", "watch 60 minutes", "Sun 03 19:00"),
        ("set alarm for tomorrow at 6", "set alarm", "Tue 29 06:00"),
        ("make breakfast saturday at 7", "make breakfast", "Sat 02 07:00"),
        ("get up friday at 5:30", "get up", "Fri 01 05:30"),
        ("order cake by jan 2 for the 9th", "order cake for the 9th", "Sat 02"),
        ("call mom next sun at 4", "call mom", "Sun 10 16:00"),
        ("hike sun morning", "hike", "Sun 03 09:00"),
        ("book dentist for friday at 3:30", "book dentist", "Fri 01 15:30"),
        ("text sam at 6 about the 8pm game tomorrow", "text sam about the 8pm game", "Tue 29 18:00"),
        ("water the plants every sunday at 10am", "water the plants every sunday", "Sun 03 10:00"),
        ("email prof by friday at noon", "email prof", "Fri 01 12:00"),
        ("return library books by the 4th", "return library books", "Mon 04"),
        ("buy stamps on the 31st, then mail cards", "buy stamps, then mail cards", "Thu 31"),
        ("finish lab report by 11:59pm tomorrow", "finish lab report", "Tue 29 23:59"),
        ("finish lab report by 11.59pm tomorrow", "finish lab report", "Tue 29 23:59"),
        ("send tuesday report by thursday", "send tuesday report", "Thu 31"),
        ("read chapter 5 by friday", "read chapter 5", "Fri 01"),
        ("buy 3 tickets for the 7pm show", "buy 3 tickets for the 7pm show", "Mon 28 19:00"),
        ("record the 8:30 game", "record the 8:30 game", "Mon 28 20:30"),
        ("leave 10 minutes before the 4pm meeting", "leave meeting", "Mon 28 15:50"),
        ("wake kids from nap at 3", "wake kids from nap", "Tue 29 15:00"),
        ("pay rent on the 1st of every month", "pay rent on the 1st of every month", "Fri 01"),
        ("pay rent on the 1st of each month at 9am", "pay rent on the 1st of each month", "Fri 01 09:00"),
        ("pay rent every month on the 1st", "pay rent every month", "Fri 01"),
        ("practice piano 30 minutes at 6", "practice piano 30 minutes", "Mon 28 18:00"),
        ("call mom at 8:15 tomorrow night", "call mom", "Tue 29 20:15"),
        ("call the bank at 9 on monday", "call the bank", "Mon 04 09:00"),
        ("wake me up at 6:15 tomorrow", "wake me up", "Tue 29 06:15"),
        ("pick up dry cleaning wed at 5:45", "pick up dry cleaning", "Wed 30 17:45"),
        ("check in for the flight a day before jan 9", "check in for the flight", "Fri 08"),
        ("take meds with food at 8 tonight", "take meds with food", "Mon 28 20:00"),
        ("send card for mom's birthday jan 14", "send card for mom's birthday", "Thu 14"),
        ("pay water bill on the 15th of every month", "pay water bill on the 15th of every month", "Fri 15"),
        ("meet at 221 baker st at 4", "meet at 221 baker st", "Mon 28 16:00"),
        ("call 555-1234 at 3pm tomorrow", "call 555-1234", "Tue 29 15:00"),
        ("buy size 10 shoes saturday", "buy size 10 shoes", "Sat 02"),
        ("apply for job 4521 by jan 15 at 5pm", "apply for job 4521", "Fri 15 17:00"),
        ("call mom at 4 or 5", "call mom or 5", "Mon 28 16:00"),
        ("movie at 7 on the 2nd", "movie", "Sat 02 19:00"),
        ("stretch in 45", "stretch in 45", "-"),
        ("ask about room 12 at 10am tomorrow", "ask about room 12", "Tue 29 10:00"),
        ("turn off oven in 25 min", "turn off oven", "Mon 28 15:45"),
        ("study for math test on the 6th from 4-6", "study for math test", "Wed 06 16:00"),
        ("dinner at 7ish", "dinner at 7ish", "-"),
        ("renew passport in 6 months", "renew passport", "Mon 28"),
        ("in 3 days call the vet", "call the vet", "Thu 31"),
        ("submit essay 2 at 11pm", "submit essay 2", "Mon 28 23:00"),
        ("eat 1/4 sandwich at 1", "eat 1/4 sandwich", "Tue 29 13:00"),
    ]

    /// Days when the calendar or the clock does something odd: when it is read, phrase, answer.
    private static let oddDays: [(now: [Int], typed: String, when: String)] = [
        ([2027, 3, 14, 8, 30], "call mom today at 1:30", "Sun 14 13:30"), // Clocks go forward.
        ([2027, 3, 14, 8, 30], "call mom today at 5", "Sun 14 17:00"),
        ([2027, 3, 14, 15, 20], "call mom today at 9", "Sun 14 21:00"),
        ([2027, 3, 14, 1, 30], "call mom in 2 hours", "Sun 14 04:30"),
        ([2027, 3, 13, 15, 20], "call mom tomorrow at 1:15", "Sun 14 13:15"),
        ([2027, 3, 13, 15, 20], "call mom tomorrow morning at 8", "Sun 14 08:00"),
        ([2027, 11, 7, 8, 30], "call mom today at 1:30", "Sun 07 13:30"), // Clocks go back.
        ([2027, 11, 7, 15, 20], "call mom today at 9", "Sun 07 21:00"),
        ([2027, 11, 6, 23, 30], "call mom in 4 hours", "Sun 07 02:30"),
        ([2027, 11, 6, 15, 20], "leave an hour before noon tomorrow", "Sun 07 11:00"),
        ([2026, 12, 31, 23, 30], "call mom tomorrow at 9", "Fri 01 09:00"),
        ([2026, 12, 31, 15, 20], "call mom on the 31st at 9am", "Sun 31 09:00"),
        ([2026, 12, 31, 15, 20], "call mom tonight at midnight", "Fri 01 00:00"),
        ([2027, 1, 31, 15, 20], "pay rent on the 30th", "Tue 30"), // February has none.
        ([2027, 1, 31, 15, 20], "pay rent on the 31st at 9am", "Wed 31 09:00"),
        ([2027, 1, 31, 15, 20], "pay rent in a month", "Sun 28"),
        ([2027, 2, 28, 15, 20], "pay rent tomorrow at 9", "Mon 01 09:00"),
        ([2027, 2, 28, 15, 20], "pay rent on the 1st", "Mon 01"),
        ([2027, 2, 28, 15, 20], "party feb 29", "Tue 29"),
        ([2027, 4, 30, 15, 20], "pay rent by the 31st", "Mon 31"),
    ]

    /// Calendar events, which end too. The second half read this way before reminders came.
    private static let events: [(typed: String, title: String, when: String)] = [
        ("Dinner tonight at 8", "Dinner", "Mon 28 20:00 to Mon 28 21:00"),
        ("Party tonight 10-1am", "Party", "Mon 28 22:00 to Tue 29 01:00"),
        ("Dinner tomorrow evening at 7pm", "Dinner", "Tue 29 19:00 to Tue 29 20:00"),
        ("Drinks friday evening 7-9", "Drinks", "Fri 01 19:00 to Fri 01 21:00"),
        ("Coffee this afternoon at 4", "Coffee", "Mon 28 16:00 to Mon 28 17:00"),
        ("Lunch day after tomorrow at noon", "Lunch", "Wed 30 12:00 to Wed 30 13:00"),
        ("Call at 5 p.m.", "Call", "Mon 28 17:00 to Mon 28 18:00"),
        ("Standup every monday 9am", "Standup every monday", "Mon 04 09:00 to Mon 04 10:00"),
        ("Dentist friday at 3:15", "Dentist", "Fri 01 15:15 to Fri 01 16:15"),
        ("Call at quarter to 5", "Call", "Mon 28 16:45 to Mon 28 17:45"),
        ("Call at quarter to 9", "Call", "Tue 29 08:45 to Tue 29 09:45"),
        ("Lunch noon-2pm", "Lunch", "Tue 29 12:00 to Tue 29 14:00"),
        ("Study 9-midnight friday", "Study", "Fri 01 21:00 to Sat 02 00:00"),
        ("Rent on the 3rd", "Rent", "Sun 03 00:00 to Mon 04 00:00"),
        ("Gym 9.30-10.30am", "Gym", "Tue 29 09:30 to Tue 29 10:30"),
        ("Dinner tonight", "Dinner", "Mon 28 20:00 to Mon 28 21:00"),
        ("Dinner tonight 7-9pm", "Dinner", "Mon 28 19:00 to Mon 28 21:00"),
        ("Class 3-5 tue", "Class", "Tue 29 15:00 to Tue 29 17:00"),
        ("Gym 7-9 tue", "Gym", "Tue 29 19:00 to Tue 29 21:00"),
        ("Class tue morning 7-9", "Class", "Tue 29 07:00 to Tue 29 09:00"),
        ("Watch the 7pm show", "Watch the 7pm show", "Mon 28 19:00 to Mon 28 20:00"),
        ("Work 7-3 tue", "Work", "Tue 29 07:00 to Tue 29 15:00"),
        ("Class 8-9:15 wed", "Class", "Wed 30 08:00 to Wed 30 09:15"),
        ("Practice 3:30-5 thu", "Practice", "Thu 31 15:30 to Thu 31 17:00"),
        ("Call at 5:30", "Call", "Mon 28 17:30 to Mon 28 18:30"),
        ("Call at 5", "Call", "Mon 28 17:00 to Mon 28 18:00"),
        ("Call at 9", "Call", "Tue 29 09:00 to Tue 29 10:00"),
        ("Gym monday 6pm", "Gym", "Mon 04 18:00 to Mon 04 19:00"),
        ("Class dec 30 10-11am", "Class", "Wed 30 10:00 to Wed 30 11:00"),
        ("Morning run", "run", "Tue 29 09:00 to Tue 29 10:00"),
        ("Party sat 10pm-1am", "Party", "Sat 02 22:00 to Sun 03 01:00"),
    ]

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    static func at(_ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: hour, minute: minute))!
    }

    private static func text(_ date: Date?, _ pattern: String = "EEE dd HH:mm") -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = calendar.timeZone
        format.dateFormat = pattern
        return date.map(format.string) ?? "-"
    }

    static func read(_ typed: String, _ now: Date, twelveHour: Bool = true) -> ReminderDraft? {
        ReminderSupport.draft(typed, now: now, calendar: calendar, twelveHour: twelveHour, lists: [])
    }

    static func run(_ suite: TestSuite) {
        for row in table {
            let same = row.morning.isEmpty
            for (now, wanted) in [(at(15, 20), row.afternoon), (at(8, 30), same ? row.afternoon : row.morning),
                                  (at(23, 30), same ? row.afternoon : row.night)] {
                let draft = read(row.typed, now)
                let got = text(draft?.due, draft?.hasTime == false ? "EEE dd" : "EEE dd HH:mm")
                suite.expect(draft?.title == row.title && got == wanted,
                             "“\(row.typed)” at \(text(now, "HH:mm")): \(draft?.title ?? "nothing"), \(got), not \(row.title), \(wanted)")
            }
        }
        func check(_ typed: String, _ title: String?, _ wanted: String, _ now: Date) {
            let draft = read(typed, now)
            let got = text(draft?.due, draft?.hasTime == false ? "EEE dd" : "EEE dd HH:mm")
            suite.expect(draft != nil && (title == nil || draft?.title == title) && got == wanted,
                         "“\(typed)”: \(draft?.title ?? "nothing"), \(got), not \(title ?? ""), \(wanted)")
        }
        for row in more { check(row.typed, row.title, row.when, at(15, 20)) }
        for row in oddDays {
            check(row.typed, nil, row.when, calendar.date(from: DateComponents(
                year: row.now[0], month: row.now[1], day: row.now[2], hour: row.now[3], minute: row.now[4]))!)
        }
        for row in events {
            let event = QuickEventParser.parse(row.typed, now: at(15, 20), calendar: calendar)
            let got = text(event?.start) + " to " + text(event?.end)
            suite.expect(event?.title == row.title && got == row.when,
                         "event “\(row.typed)”: \(event?.title ?? "nothing"), \(got), not \(row.title), \(row.when)")
        }
        suite.expect(QuickEventParser.parse("Party tonight 10-1am", now: at(23, 30), calendar: calendar)?.start == at(22, 0),
                     "a party that began tonight stays tonight")
        suite.expect(text(read("call mom at 5:30", at(15, 20), twelveHour: false)?.due) == "Tue 29 05:30"
                        && text(read("call mom at 9", at(15, 20), twelveHour: false)?.due) == "Tue 29 09:00",
                     "on a 24-hour clock 5:30 and 9 are the morning")
        suite.expect(QuickEventParser.saysTwelveHours("en_US") && !QuickEventParser.saysTwelveHours("de_DE")
                        && !QuickEventParser.saysTwelveHours("en_GB"),
                     "a 24-hour clock in the US leaves 3:15 in the afternoon")
        suite.expect(text(read("dentist friday at 3:15", at(15, 20), twelveHour: false)?.due) == "Fri 01 03:15"
                        && text(QuickEventParser.parse("Dentist friday at 3:15", now: at(15, 20), calendar: calendar, twelveHour: false)?.start) == "Fri 01 03:15",
                     "on a 24-hour clock a named day keeps 3:15 in the night")
        rows(suite)
    }

    private static func rows(_ suite: TestSuite) {
        func row(_ typed: String, _ now: Date = at(15, 20)) -> CommandBarEntry? {
            ReminderCommands.addEntry(for: typed, access: .granted, lists: [], usual: nil, now: now, calendar: calendar)
        }
        let passed = FeatureStrings.reminders.passed
        for (typed, now) in [("remind me to call mom today at 9am", at(15, 20)), ("remind me to call mom this morning", at(15, 20)),
                             ("remind me to call mom tonight at 8", at(23, 30)), ("remind me to call mom 2026-12-20", at(15, 20))] {
            suite.expect(row(typed, now)?.subtitle.contains(passed) == true, "“\(typed)” is over, and the row says so")
        }
        for typed in ["remind me to call mom today", "remind me to call mom tonight at 8", "todo call mom"] {
            suite.expect(row(typed)?.subtitle.contains(passed) == false, "“\(typed)” is still ahead")
        }
        // Each starts a timer without Reminders; with it, the reminder has to ring at the same moment.
        for (typed, seconds) in [("remind me to check back in two hours", 7200), ("remind me to go in twenty minutes", 1200),
                                 ("remind me to move in 30 seconds", 30), ("remind me to get up in 5 min 30 sec", 330),
                                 ("remind me to check back in an hour and a half", 5400)] {
            suite.expect(LauncherTimerQuery.seconds(in: typed) == seconds
                            && read(typed, at(15, 20))?.due == at(15, 20).addingTimeInterval(Double(seconds)) && row(typed) != nil,
                         "“\(typed)” rings when its timer would")
        }
        suite.expect(LauncherTimerQuery.seconds(in: "remind me to go for 20 minutes") == 1200 && row("remind me to go for 20 minutes") == nil,
                     "a length the reminder can't place stays a timer")

        let once = ReminderItem(id: "a", title: "a", due: at(9, 0)), daily = ReminderItem(id: "b", title: "b", due: at(9, 0), repeats: true)
        suite.expect(ReminderCommands.actions(for: once).map(\.id) == ["tick", "hour", "tomorrow", "openApp"]
                        && ReminderCommands.actions(for: daily).map(\.id) == ["tick", "openApp"] && once.canMove && !daily.canMove,
                     "a repeating reminder can't be moved, which would move every later one")
    }
}
