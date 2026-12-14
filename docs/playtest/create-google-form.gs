/**
 * Builds the playtest questionnaire (#414) in Google Forms.
 * The questions follow questionnaire.md; change both together.
 *
 * 1. Open https://script.google.com, make a new project and paste this file in.
 * 2. Choose createPlaytestForm and press Run. Google asks for access to your forms.
 * 3. The log shows the link for editing the form and the link for players.
 * 4. In the form's settings, check that it is published, that anyone with the link
 *    can answer without signing in, and that it does not collect email addresses.
 *    Test the player link in a private window.
 *
 * Each run makes a new form.
 */
function createPlaytestForm() {
  const form = FormApp.create('Keystone playtest: tell us how it went');
  form
    .setDescription(
      [
        'Thanks for playing! This form takes about 5 minutes. We are a student team, and your answers help us decide what to fix and improve. There are no right or wrong answers, and critical comments are as useful to us as positive ones.',
        'What we collect: your answers and the time you send them. The form does not ask for your name, email or other contact details. Please do not write names or contact details in the text boxes.',
        'Why: to improve the game and to report on the playtest in our university course. Only summaries and anonymous quotes are shared.',
        'The game also records anonymous match data, such as match length, knockouts, connection delay and browser. We do not link it to your answers.',
        'Filling in the form is your choice, and you can stop at any time before you send it. Because it is anonymous, we cannot find and delete one person\'s answers after they are sent.',
      ].join('\n\n')
    )
    .setCollectEmail(false)
    .setAllowResponseEdits(false)
    .setProgressBar(true)
    .setConfirmationMessage('Thank you! Your answers have been sent.');

  const choice = (title, options) =>
    form.addMultipleChoiceItem().setTitle(title).setChoiceValues(options).setRequired(true);
  const choiceOrOther = (title, options) => choice(title, options).showOtherOption(true);
  const checkboxes = (title, options) =>
    form
      .addCheckboxItem()
      .setTitle(title)
      .setHelpText('Choose all that apply.')
      .setChoiceValues(options)
      .setRequired(true);
  const scale = (title, low, high) =>
    form.addScaleItem().setTitle(title).setBounds(1, 5).setLabels(low, high).setRequired(true);
  const page = (title) => form.addPageBreakItem().setTitle(title);

  // 1. Your session
  form.addSectionHeaderItem().setTitle('Your session');
  choice('How many matches did you play today?', [
    'I left before my first match ended',
    '1',
    '2',
    '3 or more',
  ]);
  checkboxes('Who was in your squad?', [
    'People I know',
    'People I don\'t know',
    'Bots',
    'Not sure',
  ]);
  choice('How often do you play online multiplayer games?', [
    'Rarely',
    'Less than once a week',
    '1–3 times a week',
    '4 or more times a week',
  ]);

  // 2. The game overall
  page('The game overall');
  scale('How fun or not fun was the game?', 'Not fun at all', 'Very fun');
  choice('How did the length of a match feel?', [
    'Much too short',
    'A little too short',
    'About right',
    'A little too long',
    'Much too long',
    'I did not play long enough to tell',
  ]);
  choice('How easy or hard were your opponents?', [
    'Much too easy',
    'A little too easy',
    'About right',
    'A little too hard',
    'Much too hard',
    'I did not play long enough to tell',
  ]);

  // 3. How it ran
  page('How it ran');
  scale('How smoothly did the game run?', 'Very laggy', 'Very smooth');
  choiceOrOther('What type of device did you use to play?', ['Desktop computer', 'Laptop', 'Tablet', 'Phone']);
  choiceOrOther('Which browser did you use?', ['Chrome', 'Safari', 'Edge', 'Firefox', 'Not sure']);

  // 4. The rules
  page('The rules');
  form
    .addTextItem()
    .setTitle('In your own words, how does a squad win a match?')
    .setHelpText('"Not sure" is fine.')
    .setRequired(true);
  form
    .addGridItem()
    .setTitle('How clear was each of these while you played?')
    .setRows([
      'Placing bombs and avoiding blasts',
      'What each power-up does',
      'When and where the island collapses',
      'What you can do as a ghost',
    ])
    .setColumns(['Not clear', 'Partly clear', 'Clear', 'Did not come across it'])
    .setRequired(true);
  form.addParagraphTextItem().setTitle('If anything was unclear, what was it?');
  choice('Did you open How to Play in the game?', [
    'Yes, I read most of it',
    'Yes, I looked at part of it',
    'No, I saw it but did not open it',
    'No, I did not see it',
  ]);

  // 5. After a knockout
  page('After a knockout');
  choice('How fair or unfair are the bombs that ghosts place?', [
    'Very unfair',
    'Somewhat unfair',
    'Neither fair nor unfair',
    'Somewhat fair',
    'Very fair',
    'I don\'t know or did not see any',
  ]);
  const knockout = form
    .addMultipleChoiceItem()
    .setTitle('Were you knocked out, and did you play as a ghost?')
    .setRequired(true);

  const ghostPage = page('Playing as a ghost');
  scale('How fun or not fun was playing as a ghost?', 'Not fun at all', 'Very fun');
  scale('As a ghost, how much did you feel part of your squad?', 'Not at all', 'Very much');

  const noGhostPage = page('Not playing as a ghost');
  checkboxes('Why did you not play as a ghost?', [
    'I did not know I could',
    'I wanted to watch the match',
    'I wanted to start a new match',
    'I wanted to stop playing',
    'It was not available when I was knocked out',
  ]).showOtherOption(true);

  // 6. Last questions
  const lastPage = page('Last questions');
  scale('How likely or unlikely are you to play this game again?', 'Very unlikely', 'Very likely');
  form.addParagraphTextItem().setTitle('If you could change one thing about the game, what would it be?');

  knockout.setChoices([
    knockout.createChoice('I was knocked out and played as a ghost at least once', ghostPage),
    knockout.createChoice('I was knocked out but never played as a ghost', noGhostPage),
    knockout.createChoice('I was never knocked out', lastPage),
  ]);
  // A page break's target applies to the page before it: after the ghost page, skip to the end.
  noGhostPage.setGoToPage(lastPage);

  Logger.log('Edit the form: ' + form.getEditUrl());
  Logger.log('Link for players: ' + form.getPublishedUrl());
}
