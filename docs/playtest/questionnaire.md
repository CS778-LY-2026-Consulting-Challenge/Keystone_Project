# Playtest questionnaire (#414)

For the 15 December playtest. Players fill it in after their last match. It takes about 5 minutes: 17 questions for a player who was never knocked out, 18 or 19 for everyone else.

**The form is online.** Anyone with its link can answer without signing in. This repo is public, so the link is not written here, to keep out answers from people who did not play. `xiln630` owns the form: ask them for the link, a change or the answers.

If you change a question, change it in the form, here and in [create-google-form.gs](create-google-form.gs). The script builds a new copy of the form with its own link, so run it only if the form is lost.

Questions marked * are required.

## Message to players

Send the game link and the form link together (#417). Fill in the time and the form link first.

> Hi! You're invited to playtest our browser game, Keystone, on 15 December at [time].
>
> 1. Use a computer with a keyboard, and open the game: https://cs778.gaoharry.com/dev/?room=playtest
> 2. Wait in the lobby. We start each match for everyone.
> 3. After your last match, tell us how it went (about 5 minutes, anonymous): [form link]
>
> Please pick a nickname that is not your real name.

Before sending it, check that:

- #417 is live, and both links open in a private window.
- #421 is merged and deployed. The note below describes what that build records. If the playtest runs on an earlier build, replace the "The game also records" paragraph in the form and here with this one:

  > **The game also records match data,** such as match length, knockouts and the nickname you play with. We do not link it to your answers.

## Note at the top of the form

> Thanks for playing! This form takes about 5 minutes. We are a student team, and your answers help us decide what to fix and improve. There are no right or wrong answers, and critical comments are as useful to us as positive ones.
>
> **What we collect:** your answers and the time you send them. The form does not ask for your name, email or other contact details. Please do not write names or contact details in the text boxes.
>
> **Why:** to improve the game and to report on the playtest in our university course. Only summaries and anonymous quotes are shared.
>
> **The game also records anonymous match data,** such as match length, knockouts, connection delay and browser. We do not link it to your answers.
>
> Filling in the form is your choice, and you can stop at any time before you send it. Because it is anonymous, we cannot find and delete one person's answers after they are sent.

## 1. Your session

**1. How many matches did you play today?** *
- I left before my first match ended
- 1
- 2
- 3 or more

**2. Who was in your squad?** * (choose all that apply)
- People I know
- People I don't know
- Bots
- Not sure

**3. How often do you play online multiplayer games?** *
- Rarely
- Less than once a week
- 1–3 times a week
- 4 or more times a week

## 2. The game overall

**4. How fun or not fun was the game?** *

1 (Not fun at all) to 5 (Very fun)

**5. How did the length of a match feel?** *
- Much too short
- A little too short
- About right
- A little too long
- Much too long
- I did not play long enough to tell

**6. How easy or hard were your opponents?** *
- Much too easy
- A little too easy
- About right
- A little too hard
- Much too hard
- I did not play long enough to tell

## 3. How it ran

**7. How smoothly did the game run?** *

1 (Very laggy) to 5 (Very smooth)

**8. What type of device did you use to play?** *
- Desktop computer
- Laptop
- Tablet
- Phone
- Other

**9. Which browser did you use?** *
- Chrome
- Safari
- Edge
- Firefox
- Not sure
- Other

## 4. The rules

**10. In your own words, how does a squad win a match?** * (short answer; "not sure" is fine)

**11. How clear was each of these while you played?** *

Answer for each row: Not clear / Partly clear / Clear / Did not come across it
- Placing bombs and avoiding blasts
- What each power-up does
- When and where the island collapses
- What you can do as a ghost

**12. If anything was unclear, what was it?** (optional, long answer)

**13. Did you open How to Play in the game?** *
- Yes, I read most of it
- Yes, I looked at part of it
- No, I saw it but did not open it
- No, I did not see it

## 5. After a knockout

**14. How fair or unfair are the bombs that ghosts place?** *
- Very unfair
- Somewhat unfair
- Neither fair nor unfair
- Somewhat fair
- Very fair
- I don't know or did not see any

**15. Were you knocked out, and did you play as a ghost?** *
- I was knocked out and played as a ghost at least once → *5a*
- I was knocked out but never played as a ghost → *5b*
- I was never knocked out → *6*

### 5a. Playing as a ghost

**16a. How fun or not fun was playing as a ghost?** *

1 (Not fun at all) to 5 (Very fun)

**17a. As a ghost, how much did you feel part of your squad?** *

1 (Not at all) to 5 (Very much)

### 5b. Not playing as a ghost

**16b. Why did you not play as a ghost?** * (choose all that apply)
- I did not know I could
- I wanted to watch the match
- I wanted to start a new match
- I wanted to stop playing
- It was not available when I was knocked out
- Other

## 6. Last questions

**How likely or unlikely are you to play this game again?** *

1 (Very unlikely) to 5 (Very likely)

**If you could change one thing about the game, what would it be?** (optional, long answer)

## Message after sending

> Thank you! Your answers have been sent.

## What each question is for

| Questions | What we learn | Compare with |
|---|---|---|
| 1–3 | Whether new, casual and frequent players differ. Question 3 uses the options from the first survey (#60). | The answers in #60 |
| 4, last section | How fun it was, whether they would play again, and what they would change | Share of players who start another match (#415) |
| 5, 6 | Match pacing and bot strength | Match length and knockouts (#415) |
| 7–9 | Lag, and which devices and browsers it happens on | Ping and frame rate by browser (#415) |
| 10–13 | Which rules players misunderstood, not only which ones they say are clear | |
| 14–17 | Whether ghosts are fair and keep knocked-out players in the game | Time spent as a ghost (#415) |

**Device and browser.** The game log also records browser and screen size (#415), but not the type of device. The log and the form are not linked, so compare totals, not one person's answers.

**Marking question 10.** Count an answer as correct if it says the squad has to be the last one alive, or survive to the end of the timer. Also count it as correct if it describes the rarer ending where the last squads go out at the same time: the squad with the most hearts just before that wins, and a tie for first is a draw ([winning and ranking](../../shared/game-rules.md#winning-and-ranking)). Count "get the most kills" as incorrect.

**Reading the results.** For questions 5 and 6, leave out "I did not play long enough to tell" when you summarise the ratings, and report how many people chose it. With a small group, report counts ("7 of 12 players"), not only percentages. Call players P01, P02 and so on when quoting them (#396).
