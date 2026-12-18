// The admin page (#75): watch and control matches during playtests and load tests.
// Plain JavaScript, no framework and no build step. It polls the admin API every
// 2 seconds; server/ADMIN.md describes every route and field it uses.
//
// GitHub sign-in uses an HttpOnly session cookie and an in-memory CSRF token.
// Token-only servers retain the legacy token form. Each sign-in starts a new page
// session: signing out clears the dashboard and drops answers still on their way.
//
// The page has six tabs (overview, rooms, bots, power-ups, settings, events); the open one
// is in the URL hash. It shows in English or Chinese: STRINGS holds both, the button in the top
// bar switches, and the choice is kept in localStorage. Event types, event details and
// finish reasons stay as the server writes them, so they match the downloaded log.

'use strict';

const POLL_MS = 2000;
const EVENTS_SHOWN = 50;
// The server keeps its latest 200 events in memory. The page reads all of them so a filter,
// such as one event type, can still find 50 to show.
const EVENTS_READ = 200;
const TOKEN_KEY = 'keystone-admin-token';
const LANGUAGE_KEY = 'keystone-admin-language';
const VIEWS = ['overview', 'rooms', 'bots', 'powerups', 'skills', 'settings', 'events'];
const BOT_TIERS = ['beginner', 'regular', 'advanced'];
const POWER_UP_SPECS = [
	{ key: 'bomb', tile: 'b', weight: 24, rare: false },
	{ key: 'range', tile: 'r', weight: 24, rare: false },
	{ key: 'speed', tile: 's', weight: 14, rare: false },
	{ key: 'kick', tile: 'k', weight: 10, rare: false },
	{ key: 'shield', tile: 'p', weight: 12, rare: false },
	{ key: 'heal', tile: 'h', weight: 16, rare: false },
	{ key: 'remote', tile: 'd', weight: 4, rare: true },
	{ key: 'pierce', tile: 'x', weight: 4, rare: true },
	{ key: 'throwGlove', tile: 't', weight: 4, rare: true },
	{ key: 'bombPass', tile: 'w', weight: 4, rare: true },
	{ key: 'fastFuse', tile: 'f', weight: 8, rare: false },
	{ key: 'skull', tile: 'c', weight: 6, rare: false },
];
const COLLAPSE_WARNING_MS = 5000;
const COLLAPSE_WAVE_COUNT = 9;
// Tick time and CPU above these show amber, then red. A tick has 50 ms at 20 Hz.
const TICK_WARN_MS = 10;
const TICK_BAD_MS = 25;
const CPU_WARN = 50;
const CPU_BAD = 80;

// Strings are text or functions of the values they need. Keys used by data-i18n in
// index.html must be plain text.
const STRINGS = {
	en: {
		title: 'Keystone admin',
		switchTo: '中文',
		'tab.overview': 'Overview',
		'tab.rooms': 'Rooms',
		'tab.bots': 'Bots',
		'tab.settings': 'Settings',
		'tab.events': 'Events',
		signOut: 'Sign out',
		loginHeading: 'Sign in to Keystone admin',
		githubHelp: 'Use your approved GitHub account to manage the server.',
		githubSignIn: 'Continue with GitHub',
		checkingSession: 'Checking your session…',
		authUnavailable: 'Could not check sign-in. Check your connection and try again.',
		adminDisabled: 'Admin access is not configured on this server.',
		sessionExpired: 'Your session is no longer valid. Sign in again.',
		signingIn: 'Opening GitHub sign-in…',
		signingOut: 'Signing out…',
		signedOut: 'Signed out.',
		logoutFailed: 'Sign out could not be confirmed. Your server session may still be active. Retry sign out.',
		retry: 'Try again',
		retrySignOut: 'Retry sign out',
		signedInAs: (login) => `GitHub: ${login}`,
		'login.invalid_state': 'Sign-in expired or could not be verified. Please try again.',
		'login.denied': 'GitHub sign-in was cancelled. You can try again.',
		'login.not_allowed': 'This GitHub account is not approved for admin access.',
		'login.failed': 'GitHub sign-in failed. Please try again.',
		botsButton: 'Bots',
		noBotMatch: 'Bots join when a match starts. Start a match to see its bots here.',
		setAllBots: 'All bots in this match',
		botsHelp: 'Each bot keeps its difficulty as a ghost. Use the list below to change one bot.',
		matchOver: 'This match has finished, so its bots can no longer change.',
		difficultyFilter: 'Difficulty filter',
		allTiers: 'All difficulties',
		botStatus: 'Bot status',
		allBotStates: 'All statuses',
		aliveOnly: 'Alive only',
		ghostOnly: 'Ghosts only',
		ghostBot: 'Ghost',
		searchName: 'Search by name',
		name: 'Name',
		squadCol: 'Squad',
		difficulty: 'Difficulty',
		hearts: 'Hearts',
		position: 'Position',
		bombsCol: 'Bombs',
		rangeCol: 'Range',
		speedCol: 'Speed',
		noBots: 'No bot matches the filter.',
		noBotsInMatch: 'This match has no bots.',
		botsSummary: (alive, total, ghosts, counts) => `${alive} of ${total} alive · ${ghosts} ghosts · ${counts}`,
		'tier.beginner': 'Beginner',
		'tier.regular': 'Regular',
		'tier.advanced': 'Advanced',
		'done.allBots': (tier, count) => `${count} bots are now ${tier}.`,
		'done.oneBot': (name, tier) => `${name} is now ${tier}.`,
		tokenHeading: 'Admin token',
		tokenHelp: 'Paste the admin token once. It stays in this browser.',
		connect: 'Connect',
		players: 'Players',
		rooms: 'Rooms',
		room: 'Room',
		humans: 'Humans',
		bots: 'Bots',
		alive: 'Alive',
		ghosts: 'Ghosts',
		connected: 'Connected',
		ready: 'Ready',
		phaseCounts: (lobby, playing, finished) => `${lobby} lobby · ${playing} playing · ${finished} finished`,
		server: 'Server',
		uptime: 'Uptime',
		connections: 'Connections',
		tickTime: 'Tick time',
		tickBudget: 'Budget 50 ms',
		cpu: 'CPU',
		outgoing: 'Outgoing',
		metricHistory: 'Last 5 minutes',
		tickP95: 'Tick time (p95)',
		outgoingRate: 'Outgoing traffic rate',
		waitingForSamples: 'Waiting for metric samples…',
		fiveMinutesAgo: '5 min ago',
		now: 'Now',
		latestSample: (value) => `Latest: ${value}`,
		memory: 'Memory',
		heapUsed: (size) => `Heap ${size}`,
		reconnects: 'Reconnects',
		sinceStart: 'Since the server started',
		results: 'Recent results',
		ended: 'Ended',
		winner: 'Winner',
		length: 'Length',
		reason: 'Reason',
		roomsHelp: 'Start forces a lobby to start now. Reset starts a fresh match with the connected players. End finishes a running match and ranks the squads. Start and Reset use the next match settings.',
		'phase.lobby': 'Lobby',
		'phase.playing': 'Playing',
		'phase.finished': 'Finished',
		playtest: 'Playtest',
		playtestRoom: (invite) => `Playtest (${invite})`,
		playtestWaiting: 'Waiting for admin',
		start: 'Start',
		reset: 'Reset',
		end: 'End',
		timeLeft: (time) => `${time} left`,
		lasted: (time) => `lasted ${time}`,
		waiting: 'Waiting for players',
		starting: 'Starting',
		startsIn: (time) => `Starts in ${time}`,
		resultText: (winner, reason) => `Result: ${winner} (${reason})`,
		noWinner: 'no winner',
		squad: (id) => `squad ${id}`,
		noRooms: 'No rooms yet. A room appears here when someone creates one in the game.',
		nextMatch: 'Next match',
		currentMatch: 'Current match',
		settingsHelp: 'These apply to matches that start after you save, including rooms already in the lobby. Ghost settings survive a restart; bot fill and collapse timing reset to defaults.',
		ghostCooldownSeconds: 'Ghost bomb cooldown',
		wavePreview: 'Preview collapse times',
		waveNumber: 'Wave',
		waveWarning: 'Warning',
		waveHit: 'Collapse',
		waveRemaining: 'Time left',
		noWaves: 'This map has no collapse waves.',
		collapseSummary: (waves, finalAt, lastAt, duration) => `${waves} waves · final stage at ${finalAt} · last collapse at ${lastAt} (match ${duration})`,
		collapseExceedsMatch: (lastAt, duration) => `Last collapse at ${lastAt} exceeds the ${duration} match length.`,
		collapseMinSeconds: (minSeconds) => `Collapse start and interval must each be at least ${minSeconds} s.`,
		minutes: 'min',
		timeSeconds: 'sec',
		invalidCollapseTime: 'Enter whole minutes from zero and seconds from 0 to 59.999.',
		seconds: 's',
		save: 'Save',
		undo: 'Undo',
		allSettings: 'All settings',
		pickMatch: 'Match to compare with',
		setting: 'Setting',
		noMatch: 'No match is running',
		roomOption: (invite, phase) => `Room ${invite} · ${phase}`,
		eventFilter: 'Event filter',
		'filter.noHits': 'All except hits',
		'filter.all': 'All events',
		'filter.type': (type) => `Only ${type}`,
		eventsHelp: 'Latest 50 matching events, newest first.',
		viewMatchEvents: 'View events',
		matchEventsTitle: (invite) => `Room ${invite} · Match events`,
		matchEventsHelp: 'Latest 200 events for this match, newest first.',
		matchEventsLoading: 'Loading match events…',
		matchEventsUnavailable: 'This match is no longer listed. Its events are in the downloadable log.',
		matchEventsFailed: 'Could not load match events. Retrying…',
		close: 'Close',
		downloadLog: 'Download the log',
		time: 'Time',
		event: 'Event',
		details: 'Details',
		noEvents: 'No events to show.',
		noResults: 'No match has ended since this server started.',
		cancel: 'Cancel',
		notConnected: 'Not connected',
		tokenRefused: 'The token was refused. Paste it again.',
		live: (time) => `Live · ${time}`,
		unreachable: (error) => `Cannot reach the admin API: ${error}`,
		failed: (error) => `It did not work: ${error}`,
		matchMoved: 'The room has started another match since you looked. Check the room and try again.',
		connecting: 'Connecting…',
		'confirm.resetTitle': (invite) => `Reset room ${invite}?`,
		'confirm.reset': (players) => `A fresh match starts now for ${players === 1 ? '1 connected player' : `${players} connected players`}, `
			+ 'with bots in the empty seats and the next match settings. The current match ends without a winner.',
		'confirm.endTitle': (invite) => `End the match in room ${invite}?`,
		'confirm.end': 'The match finishes now and squads are ranked as if time ran out.',
		'done.start': (invite) => `Room ${invite} started.`,
		'done.reset': (invite) => `Room ${invite} reset.`,
		'done.end': (invite) => `Match in room ${invite} ended.`,
		'done.save': 'Saved. The next match uses these settings.',
		'done.download': 'Log downloaded.',
		on: 'on',
		off: 'off',
		'setting.map': 'Map',
		'setting.movement': 'Movement mode',
		'setting.movementFree': 'Free movement',
		'setting.hurtRadius': 'Blast hurtbox radius',
		'setting.colliderRadius': 'Wall collider radius',
		'setting.nudgeReach': 'Corner assist',
		unitUnits: 'units',
		invalidMovement: 'Hurt radius and corner assist must be 0–120, and collider radius 1–120.',
		freeMovement: ({ maxUnitsPerTick, colliderRadius = 90, nudgeReach, move2Fallback, hurtRadius }) =>
			`Free · ${maxUnitsPerTick}/tick · collider ${colliderRadius} · nudge ${nudgeReach} · move2 ${t(move2Fallback ? 'on' : 'off')} · hurt radius ${hurtRadius}`,
		'setting.movementSpeed': 'Movement speed (tiles/s)',
		'setting.countdownMs': 'Lobby countdown',
		'setting.matchDurationMs': 'Match length',
		'setting.collapseStartMs': 'First collapse',
		'setting.collapseIntervalMs': 'Time between collapses',
		'setting.finalStageAtMs': 'Final stage at',
		'setting.ghostsEnabled': 'Ghosts',
		'setting.ghostBombCooldownMs': 'Ghost bomb cooldown',
		'setting.botFillEnabled': 'Bot fill',
		'setting.maxBots': 'Max bots',
		'setting.botMix': 'Bot mix',
		'setting.powerUpShare': 'Wall drop chance',
		'setting.enabledPowerUps': 'Power-ups',
		'tab.powerups': 'Power-ups',
		'tab.skills': 'Skills',
		skillsNext: 'Class skills in next match',
		skillsHelp: 'Matches that have started keep the values they started with.',
		skillsDefaults: 'Defaults',
		'skillClass.hothead': 'Hothead: Self-destruct',
		'skillClass.nugget': 'Nugget: Head throw',
		'skillClass.pot': 'Pot: Lid down',
		'skillClass.mushy': 'Mushy: Parasite',
		'skillClass.magnet': 'Magnet: Catch',
		'skill.selfDestructDelayMs': 'Delay before it goes off',
		'skill.selfDestructRange': 'Range',
		'skill.selfDestructHearts': 'Hearts it costs Hothead',
		'skill.selfDestructShape': 'Shape',
		'skill.selfDestructCooldownMs': 'Cooldown',
		'skill.headThrowDistance': 'Throw distance',
		'skill.headThrowFlightMs': 'Flight time',
		'skill.headThrowCooldownMs': 'Cooldown',
		'skill.lidDownMs': 'Time in the pot',
		'skill.lidBounceRange': 'Bounce range',
		'skill.lidDownCooldownMs': 'Cooldown after blocking a hit',
		'skill.lidDownMissCooldownMs': 'Cooldown when nothing hit',
		'skill.parasiteReach': 'Reach',
		'skill.parasiteMs': 'Ride time limit (0 = until the host is hurt)',
		'skill.parasiteCooldownMs': 'Cooldown',
		'skill.parasiteViewTiles': 'Rival can see (0: no limit)',
		'skill.catchReach': 'Reach',
		'skill.catchMax': 'Bombs caught at once',
		'skill.catchHoldMs': 'Hold time',
		'skill.catchCooldownMs': 'Cooldown',
		'shape.diamond': 'Diamond',
		'shape.square': 'Square',
		'shape.spread': 'Spreading rings',
		unitTiles: 'tiles',
		unitHearts: 'hearts',
		unitBombs: 'bombs',
		skillsOutOfRange: (name, min, max) => `${name} must be from ${min} to ${max}.`,
		'done.skills': 'Saved. The next match uses these skill values.',
		powerUpsNext: 'Power-ups in next match',
		powerUpsHelp: (chance) => `Toggle which power-ups can appear inside breakable walls in matches that start after you save. Breakable walls currently have a ${chance} drop chance (POWER_UP_SHARE); percentages show each enabled item's share among actual drops. These toggles return to their defaults after a server restart. Throw Glove is off by default.`,
		powerUpsHelpZero: 'Toggle which power-ups are enabled for matches that start after you save. This server has POWER_UP_SHARE set to 0%, so breakable walls will not hide any power-ups even when items are enabled. Percentages show each enabled item\'s share among actual drops. These toggles return to their defaults after a server restart. Throw Glove is off by default.',
		powerUpsEnableAll: 'Enable all',
		powerUpsDisableAll: 'Disable all',
		powerUpsCompare: 'Current vs next match',
		powerUpCol: 'Power-up',
		powerUpDropShareCol: 'Share of drops',
		powerUpShareTitle: (pct) => `${pct} of actual power-up drops`,
		powerUpRare: 'Rare',
		powerUpsEnabledCount: (enabled, total) => `${enabled} / ${total} on`,
		powerUpsZeroDropNote: 'POWER_UP_SHARE is 0% on this server — breakable walls will not hide any power-ups regardless of these toggles.',
		powerUpsAllOffNote: 'All power-ups are off — breakable walls will not hide any power-ups in the next match.',
		'done.powerUps': 'Saved. The next match uses these power-up toggles.',
		powerUpsAllOn: (total) => `All on (${total}/${total})`,
		powerUpsAllOff: (total) => `All off (0/${total})`,
		powerUpsSummaryOff: (enabled, total, names) => `${enabled}/${total} · off: ${names}`,
		powerUpsSummaryOn: (enabled, total, names) => `${enabled}/${total} · on: ${names}`,
		'powerUp.bomb': 'Bomb',
		'powerUp.range': 'Range',
		'powerUp.speed': 'Speed',
		'powerUp.kick': 'Kick',
		'powerUp.shield': 'Shield',
		'powerUp.heal': 'Heal',
		'powerUp.remote': 'Remote',
		'powerUp.pierce': 'Pierce',
		'powerUp.throwGlove': 'Throw Glove',
		'powerUp.bombPass': 'Bomb Pass',
		'powerUp.fastFuse': 'Fast Fuse',
		'powerUp.skull': 'Mischief Skull',
		'powerUpDesc.bomb': '+1 active bomb (up to 4)',
		'powerUpDesc.range': '+1 blast reach (up to 4 tiles)',
		'powerUpDesc.speed': 'Faster movement (up to 2; 1 for bots)',
		'powerUpDesc.kick': 'Walk into a bomb to slide it',
		'powerUpDesc.shield': 'Blocks the next hit',
		'powerUpDesc.heal': 'Restores 1 heart (up to 3)',
		'powerUpDesc.remote': 'Press E to detonate all your bombs',
		'powerUpDesc.pierce': 'Blasts pass through breakable walls',
		'powerUpDesc.throwGlove': 'Press F to lob a bomb over walls',
		'powerUpDesc.bombPass': 'Walk through active bombs',
		'powerUpDesc.fastFuse': 'Bombs detonate faster (1.2 s instead of 2 s)',
		'powerUpDesc.skull': 'Applies a random 8 s curse that transfers on contact',
		mixNow: 'This match · redistribute by count',
		mixNowHelp: 'Set counts for all bots, including ghosts. Applying randomly reassigns tiers and replaces individual edits.',
		mixNowOver: 'This match has finished, so its bots can no longer change.',
		mixEven: 'Split evenly',
		mixCurrent: 'Back to current',
		mixApply: 'Apply to this match',
		mixNext: 'New matches · default percentages',
		mixNextHelp: 'Set the starting mix for new and reset matches. Matches in progress keep their current tiers.',
		mixDefault: 'Usual split',
		mixDefaultHelp: '5 to 10 advanced bots; the rest split at random between beginner and regular.',
		mixCustom: 'Custom percentages',
		mixNowCount: (count) => `now ${count}`,
		mixTotal: 'Total',
		mixTotalBots: (total, needed) => `${total} / ${needed} bots`,
		mixTotalPercent: (total) => `${total} / 100 %`,
		mixPreview: (count, counts) => count === 0 ? 'No bots will be added' : `With ${count} ${count === 1 ? 'bot' : 'bots'}: ${counts}`,
		mixNeedTotal: (needed) => `The counts must add up to ${needed}.`,
		mixNeedHundred: 'The percentages must add up to 100.',
		'done.mix': (counts) => `Bot mix applied: ${counts}.`,
		'done.mixNext': 'Saved. The next match uses this bot mix.',
		usualSplit: 'usual split',
		unitBots: 'bots',
	},
	zh: {
		title: 'Keystone 管理',
		switchTo: 'English',
		'tab.overview': '概览',
		'tab.rooms': '房间',
		'tab.bots': '机器人',
		'tab.settings': '设置',
		'tab.events': '事件',
		signOut: '退出',
		loginHeading: '登录 Keystone 管理后台',
		githubHelp: '使用已获授权的 GitHub 账号管理服务器。',
		githubSignIn: '使用 GitHub 登录',
		checkingSession: '正在检查登录状态…',
		authUnavailable: '无法检查登录状态。请检查网络后重试。',
		adminDisabled: '这个服务器尚未配置管理权限。',
		sessionExpired: '登录状态已失效，请重新登录。',
		signingIn: '正在打开 GitHub 登录…',
		signingOut: '正在退出…',
		signedOut: '已退出。',
		logoutFailed: '无法确认退出。服务器上的登录可能仍然有效，请重试退出。',
		retry: '重试',
		retrySignOut: '重试退出',
		signedInAs: (login) => `GitHub：${login}`,
		'login.invalid_state': '登录已超时或无法验证，请重试。',
		'login.denied': '已取消 GitHub 登录，可以重新尝试。',
		'login.not_allowed': '这个 GitHub 账号没有管理权限。',
		'login.failed': 'GitHub 登录失败，请重试。',
		botsButton: '机器人',
		noBotMatch: '机器人在对局开始时加入。开始一局后，这里会显示它的机器人。',
		setAllBots: '本局全部机器人',
		botsHelp: '机器人变成幽灵后保留原难度。要单独调整，请在下方名单中修改。',
		matchOver: '这局已经结束，机器人不能再修改。',
		difficultyFilter: '难度筛选',
		allTiers: '全部难度',
		botStatus: '机器人状态',
		allBotStates: '全部状态',
		aliveOnly: '只看存活',
		ghostOnly: '只看幽灵',
		ghostBot: '幽灵',
		searchName: '按名字搜索',
		name: '名字',
		squadCol: '小队',
		difficulty: '难度',
		hearts: '血量',
		position: '位置',
		bombsCol: '炸弹',
		rangeCol: '范围',
		speedCol: '速度',
		noBots: '没有符合条件的机器人。',
		noBotsInMatch: '这局没有机器人。',
		botsSummary: (alive, total, ghosts, counts) => `存活 ${alive} / ${total} · 幽灵 ${ghosts} · ${counts}`,
		'tier.beginner': '简单',
		'tier.regular': '普通',
		'tier.advanced': '困难',
		'done.allBots': (tier, count) => `${count} 个机器人已设为${tier}。`,
		'done.oneBot': (name, tier) => `${name} 已设为${tier}。`,
		tokenHeading: '管理令牌',
		tokenHelp: '管理令牌只需粘贴一次，会保存在这个浏览器里。',
		connect: '连接',
		players: '玩家',
		rooms: '房间',
		room: '房间',
		humans: '真人',
		bots: '机器人',
		alive: '存活',
		ghosts: '幽灵',
		connected: '已连接',
		ready: '已准备',
		phaseCounts: (lobby, playing, finished) => `大厅 ${lobby} · 对局中 ${playing} · 已结束 ${finished}`,
		server: '服务器',
		uptime: '运行时长',
		connections: '连接数',
		tickTime: '每帧耗时',
		tickBudget: '上限 50 ms',
		cpu: 'CPU',
		outgoing: '出站流量',
		metricHistory: '最近 5 分钟',
		tickP95: '每帧耗时（p95）',
		outgoingRate: '出站流量速率',
		waitingForSamples: '正在等待指标采样…',
		fiveMinutesAgo: '5 分钟前',
		now: '现在',
		latestSample: (value) => `最新采样：${value}`,
		memory: '内存',
		heapUsed: (size) => `堆 ${size}`,
		reconnects: '重连次数',
		sinceStart: '服务器启动以来',
		results: '最近结果',
		ended: '结束时间',
		winner: '胜者',
		length: '时长',
		reason: '原因',
		roomsHelp: '“开始”让大厅立即开局。“重置”让已连接的玩家马上开一局新的。“结束”结束正在进行的对局并给各小队排名。“开始”和“重置”使用下一局的设置。',
		'phase.lobby': '大厅',
		'phase.playing': '对局中',
		'phase.finished': '已结束',
		playtest: '测试房',
		playtestRoom: (invite) => `测试房 (${invite})`,
		playtestWaiting: '等待管理员开始',
		start: '开始',
		reset: '重置',
		end: '结束',
		timeLeft: (time) => `剩余 ${time}`,
		lasted: (time) => `用时 ${time}`,
		waiting: '等待玩家',
		starting: '即将开始',
		startsIn: (time) => `${time} 后开始`,
		resultText: (winner, reason) => `结果：${winner}（${reason}）`,
		noWinner: '无胜者',
		squad: (id) => `小队 ${id}`,
		noRooms: '还没有房间。有人在游戏里创建房间后会显示在这里。',
		nextMatch: '下一局',
		currentMatch: '当前对局',
		settingsHelp: '保存后开始的对局会使用这些设置，已经在大厅的房间也一样。幽灵设置在重启后保留，机器人填充和塌陷节奏在重启后恢复默认值。',
		ghostCooldownSeconds: '幽灵炸弹冷却',
		wavePreview: '预览每一波塌陷时间',
		waveNumber: '波次',
		waveWarning: '预警时间',
		waveHit: '塌陷时间',
		waveRemaining: '对局剩余',
		noWaves: '当前地图没有塌陷波次。',
		collapseSummary: (waves, finalAt, lastAt, duration) => `共 ${waves} 波 · 决赛阶段开始于 ${finalAt} · 最后一波于 ${lastAt}（对局 ${duration}）`,
		collapseExceedsMatch: (lastAt, duration) => `最后一波在 ${lastAt}，超过了 ${duration} 的对局时长。`,
		collapseMinSeconds: (minSeconds) => `第一次塌陷和塌陷间隔都必须至少为 ${minSeconds} 秒。`,
		minutes: '分',
		timeSeconds: '秒',
		invalidCollapseTime: '分钟请填写非负整数，秒数范围为 0 至 59.999。',
		seconds: '秒',
		save: '保存',
		undo: '撤销',
		allSettings: '全部设置',
		pickMatch: '要对比的对局',
		setting: '设置项',
		noMatch: '没有进行中的对局',
		roomOption: (invite, phase) => `房间 ${invite} · ${phase}`,
		eventFilter: '事件筛选',
		'filter.noHits': '除 hit 以外的全部',
		'filter.all': '全部事件',
		'filter.type': (type) => `只看 ${type}`,
		eventsHelp: '最近 50 条符合条件的事件，最新的在上面。',
		viewMatchEvents: '查看事件',
		matchEventsTitle: (invite) => `房间 ${invite} · 对局事件`,
		matchEventsHelp: '本局最近 200 条事件，最新的在上面。',
		matchEventsLoading: '正在加载对局事件…',
		matchEventsUnavailable: '房间已关闭或已开始新一局。可以下载日志查看本局的事件。',
		matchEventsFailed: '加载对局事件失败，正在重试…',
		close: '关闭',
		downloadLog: '下载日志',
		time: '时间',
		event: '事件',
		details: '详情',
		noEvents: '没有可显示的事件。',
		noResults: '服务器启动以来还没有结束的对局。',
		cancel: '取消',
		notConnected: '未连接',
		tokenRefused: '令牌被拒绝，请重新粘贴。',
		live: (time) => `实时 · ${time}`,
		unreachable: (error) => `无法连接管理 API：${error}`,
		failed: (error) => `操作失败：${error}`,
		matchMoved: '这个房间已经换成了另一局。请先看看房间现在的状态，再重试。',
		connecting: '正在连接…',
		'confirm.resetTitle': (invite) => `重置房间 ${invite}？`,
		'confirm.reset': (players) => `将立即为 ${players} 名已连接的玩家开一局新的，空位由机器人补上，并使用下一局的设置。当前对局直接结束，没有胜者。`,
		'confirm.endTitle': (invite) => `结束房间 ${invite} 的对局？`,
		'confirm.end': '对局立即结束，各小队按时间耗尽的规则排名。',
		'done.start': (invite) => `房间 ${invite} 已开始。`,
		'done.reset': (invite) => `房间 ${invite} 已重置。`,
		'done.end': (invite) => `房间 ${invite} 的对局已结束。`,
		'done.save': '已保存，下一局会使用这些设置。',
		'done.download': '日志已下载。',
		on: '开',
		off: '关',
		'setting.map': '地图',
		'setting.movement': '移动模式',
		'setting.movementFree': '自由移动',
		'setting.hurtRadius': '受击判定半径',
		'setting.colliderRadius': '碰墙碰撞半径',
		'setting.nudgeReach': '转角辅助',
		unitUnits: '单位',
		invalidMovement: '受击半径和转角辅助需为 0–120 的整数，碰撞半径需为 1–120 的整数。',
		freeMovement: ({ maxUnitsPerTick, colliderRadius = 90, nudgeReach, move2Fallback, hurtRadius }) =>
			`自由移动 · 每刻 ${maxUnitsPerTick} · 碰撞半径 ${colliderRadius} · 转角辅助 ${nudgeReach} · 备用方向${t(move2Fallback ? 'on' : 'off')} · 受击半径 ${hurtRadius}`,
		'setting.movementSpeed': '移动速度（格/秒）',
		'setting.countdownMs': '大厅倒计时',
		'setting.matchDurationMs': '对局时长',
		'setting.collapseStartMs': '第一次塌陷',
		'setting.collapseIntervalMs': '塌陷间隔',
		'setting.finalStageAtMs': '决赛阶段开始于',
		'setting.ghostsEnabled': '幽灵',
		'setting.ghostBombCooldownMs': '幽灵炸弹冷却',
		'setting.botFillEnabled': '机器人填充',
		'setting.maxBots': '机器人上限',
		'setting.botMix': '机器人难度分配',
		'setting.powerUpShare': '墙内道具掉落率',
		'setting.enabledPowerUps': '道具',
		'tab.powerups': '道具',
		'tab.skills': '技能',
		skillsNext: '下一局的职业技能',
		skillsHelp: '已经开始的比赛继续用开局时的数值。',
		skillsDefaults: '恢复默认',
		'skillClass.hothead': '火人：自爆',
		'skillClass.nugget': '金块：扔头',
		'skillClass.pot': '锅：盖锅',
		'skillClass.mushy': '蘑菇：寄生',
		'skillClass.magnet': '磁铁：吸弹',
		'skill.selfDestructDelayMs': '爆炸前的延迟',
		'skill.selfDestructRange': '范围',
		'skill.selfDestructHearts': '火人自己扣的血',
		'skill.selfDestructShape': '形状',
		'skill.selfDestructCooldownMs': '冷却',
		'skill.headThrowDistance': '扔出距离',
		'skill.headThrowFlightMs': '飞行时间',
		'skill.headThrowCooldownMs': '冷却',
		'skill.lidDownMs': '躲在锅里的时间',
		'skill.lidBounceRange': '反弹范围',
		'skill.lidDownCooldownMs': '挡住攻击后的冷却',
		'skill.lidDownMissCooldownMs': '没被打中时的冷却',
		'skill.parasiteReach': '距离',
		'skill.parasiteMs': '寄生时间上限（0 = 直到宿主受伤）',
		'skill.parasiteCooldownMs': '冷却',
		'skill.parasiteViewTiles': '被寄生对手的视野（0 为不遮挡）',
		'skill.catchReach': '距离',
		'skill.catchMax': '一次吸几个炸弹',
		'skill.catchHoldMs': '拿住的时间',
		'skill.catchCooldownMs': '冷却',
		'shape.diamond': '菱形',
		'shape.square': '方形',
		'shape.spread': '一圈圈扩散',
		unitTiles: '格',
		unitHearts: '颗心',
		unitBombs: '个',
		skillsOutOfRange: (name, min, max) => `${name}必须在 ${min} 到 ${max} 之间。`,
		'done.skills': '已保存，下一局会使用这些技能数值。',
		powerUpsNext: '下一局道具',
		powerUpsHelp: (chance) => `控制保存后新开对局中可从可破坏墙掉落的道具。当前服务器墙内掉落率（POWER_UP_SHARE）为 ${chance}，右侧百分比表示各已开启道具在实际掉落中的占比；重启服务器后会恢复默认设置，投掷手套默认关闭。`,
		powerUpsHelpZero: '控制保存后新开对局中启用的道具。当前服务器墙内掉落率（POWER_UP_SHARE）为 0%，即使开启道具，可破坏墙也不会生成隐藏道具。右侧百分比表示各已开启道具在实际掉落中的占比；重启服务器后会恢复默认设置，投掷手套默认关闭。',
		powerUpsEnableAll: '全部开启',
		powerUpsDisableAll: '全部关闭',
		powerUpsCompare: '当前对局与下一局对比',
		powerUpCol: '道具',
		powerUpDropShareCol: '占掉落比例',
		powerUpShareTitle: (pct) => `占实际掉落道具的 ${pct}`,
		powerUpRare: '稀有',
		powerUpsEnabledCount: (enabled, total) => `已开 ${enabled} / ${total}`,
		powerUpsZeroDropNote: '当前服务器 POWER_UP_SHARE 为 0%，无论此处开关如何，可破坏墙都不会生成任何道具。',
		powerUpsAllOffNote: '所有道具均已关闭，下一局的可破坏墙将不会生成任何道具。',
		'done.powerUps': '已保存，下一局会使用这些道具开关。',
		powerUpsAllOn: (total) => `全部开启（${total}/${total}）`,
		powerUpsAllOff: (total) => `全部关闭（0/${total}）`,
		powerUpsSummaryOff: (enabled, total, names) => `${enabled}/${total} · 已关：${names}`,
		powerUpsSummaryOn: (enabled, total, names) => `${enabled}/${total} · 已开：${names}`,
		'powerUp.bomb': '炸弹上限',
		'powerUp.range': '爆炸范围',
		'powerUp.speed': '移速提升',
		'powerUp.kick': '踢炸弹',
		'powerUp.shield': '护盾',
		'powerUp.heal': '回血',
		'powerUp.remote': '遥控引爆',
		'powerUp.pierce': '穿透爆炸',
		'powerUp.throwGlove': '投掷手套',
		'powerUp.bombPass': '穿弹靴',
		'powerUp.fastFuse': '速爆引信',
		'powerUp.skull': '恶作剧骷髅',
		'powerUpDesc.bomb': '同时可放置的炸弹 +1（最多 4 个）',
		'powerUpDesc.range': '爆炸范围 +1 格（最多 4 格）',
		'powerUpDesc.speed': '移动更快（玩家上限 2，机器人上限 1）',
		'powerUpDesc.kick': '撞向炸弹使其滑行',
		'powerUpDesc.shield': '抵挡下一次伤害',
		'powerUpDesc.heal': '恢复 1 颗心（上限 3 颗）',
		'powerUpDesc.remote': '按 E 立即引爆所有自己的炸弹',
		'powerUpDesc.pierce': '爆炸穿透可破坏墙',
		'powerUpDesc.throwGlove': '按 F 将炸弹向前抛出越过障碍',
		'powerUpDesc.bombPass': '可直接穿过已放置的炸弹',
		'powerUpDesc.fastFuse': '炸弹引爆更快（1.2 秒而非 2 秒）',
		'powerUpDesc.skull': '施加 8 秒随机诅咒，接触其他玩家可传染',
		mixNow: '本局 · 按人数重新分配',
		mixNowHelp: '包含存活和幽灵机器人。应用后会按人数随机重新分配难度，覆盖本局的单独调整。',
		mixNowOver: '这局已经结束，机器人不能再修改。',
		mixEven: '平均分配',
		mixCurrent: '恢复为当前',
		mixApply: '应用到这局',
		mixNext: '新对局 · 默认难度比例',
		mixNextHelp: '仅在新开或重置对局时生效，当前对局的难度保持不变。',
		mixDefault: '默认规则',
		mixDefaultHelp: '5 到 10 个困难机器人，其余随机分成简单和普通。',
		mixCustom: '自定义比例',
		mixNowCount: (count) => `当前 ${count}`,
		mixTotal: '合计',
		mixTotalBots: (total, needed) => `${total} / ${needed} 个`,
		mixTotalPercent: (total) => `${total} / 100 %`,
		mixPreview: (count, counts) => count === 0 ? '不会添加机器人' : `以 ${count} 个机器人为例：${counts}`,
		mixNeedTotal: (needed) => `合计必须等于 ${needed}。`,
		mixNeedHundred: '百分比合计必须等于 100。',
		'done.mix': (counts) => `已应用难度分配：${counts}。`,
		'done.mixNext': '已保存，下一局会使用这个难度分配。',
		usualSplit: '默认规则',
		unitBots: '个',
	},
};

const $ = (id) => document.getElementById(id);

let language = localStorage.getItem(LANGUAGE_KEY)
	?? (navigator.language?.toLowerCase().startsWith('zh') ? 'zh' : 'en');
let token = null; // A saved legacy token is considered only after checking server configuration.
let authMethod = null;
let csrfToken = null;
let githubUser = null;
let githubEnabled = false;
let tokenEnabled = false;
let authReady = false;
let authMessage = 'checkingSession';
let logoutCredentials = null; // Kept only until the server confirms revocation.
let logoutPending = false;
let pollTimer = null;
let lastState = null;
let lastEvents = null;
let matchEvents = null;
let shownSettings = null; // The nextMatchSettings the form was last filled from.
let lastSettingValues = null; // Form values after the last programmatic sync or edit check.
const editedSettings = new Set(); // Fields the user has edited locally since their last settle.
const inFlightSettings = Object.create(null); // Field -> active POST /admin/api/config count.
const settingEditSeq = Object.create(null); // Field -> monotonic local edit counter.
let settingsRoomId = null; // The room whose settings fill the "Current match" column.
let shownPowerUps = null; // The nextMatchSettings.enabledPowerUps the Power-ups form was last filled from.
let lastPowerUpValues = null; // Form values after the last programmatic sync or edit check.
const editedPowerUps = new Set(); // Power-up kinds edited locally since their last settle.
const inFlightPowerUps = Object.create(null); // Kind -> active POST /admin/api/config count.
const powerUpEditSeq = Object.create(null); // Kind -> monotonic local edit counter.
let powerUpSavesInFlight = 0; // Active Power-ups POST requests; disables Save until settled.
let powerUpsRoomId = null; // The room whose power-ups fill the "Current match" column.
let eventFilter = 'noHits';
let botsRoomId = null; // The match shown on the bots tab.
let botsData = null; // The last GET /admin/api/bots answer for that match.
let botTierFilter = 'all';
let mixNowFilledFor = null; // The match whose counts are in the "this match" form; refilled only when it changes.
let shownMix; // The nextMatchSettings.botMix the "next match" form was last filled from.
let status = { key: 'notConnected', values: [], kind: '' }; // Kept as a key so it can be translated.
let session = 0; // Bumped for every auth transition; answers from an older session are dropped.
const inviteCodes = new Map(); // roomId -> invite code, kept after a room closes.
const eventTypes = new Set(); // Every event type seen, for the filter.

// Looks up a string in the current language, falling back to English, and fills in its values.
function t(key, ...values) {
	const text = STRINGS[language][key] ?? STRINGS.en[key] ?? key;
	return typeof text === 'function' ? text(...values) : text;
}

// --- Talking to the API -------------------------------------------------------

class Unauthorized extends Error {}

async function api(method, path, body) {
	const unsafe = !['GET', 'HEAD', 'OPTIONS'].includes(method);
	if (authMethod === 'github' && unsafe && !csrfToken) throw new Unauthorized();
	const response = await fetch(path, {
		method,
		cache: 'no-store',
		credentials: 'same-origin',
		headers: {
			...(token ? { Authorization: `Bearer ${token}` } : {}),
			...(authMethod === 'github' && unsafe ? { 'X-CSRF-Token': csrfToken } : {}),
			...(body === undefined ? {} : { 'Content-Type': 'application/json' }),
		},
		body: body === undefined ? undefined : JSON.stringify(body),
	});
	if (response.status === 401 || (response.status === 403 && authMethod === 'github')) throw new Unauthorized();
	if (!response.ok) {
		const body = await response.json().catch(() => null);
		const error = new Error(body?.error ? `${body.error} (HTTP ${response.status})` : `HTTP ${response.status}`);
		error.status = response.status;
		error.body = body;
		throw error;
	}
	return response;
}

let pollId = 0;

// Commands and tab switches poll at once; only the latest poll schedules the next one.
async function poll() {
	if (!hasAuthentication()) return;
	clearTimeout(pollTimer);
	const mine = session;
	const id = ++pollId;
	try {
		const [state, { events }] = await Promise.all([
			api('GET', '/admin/api/state').then((r) => r.json()),
			api('GET', `/admin/api/events?limit=${EVENTS_READ}`).then((r) => r.json()),
		]);
		if (mine !== session || id !== pollId) return; // A newer poll or session superseded this answer.
		for (const room of state.rooms) inviteCodes.set(room.roomId, room.inviteCode);
		lastState = state;
		lastEvents = events;
		await loadBots(id, mine);
		if (mine !== session || id !== pollId) return;
		render();
		for (const panel of ['dashboard', 'tabs']) $(panel).hidden = false;
		setStatus('live', [new Date().toLocaleTimeString(locale())], 'live');
		loadMatchEvents();
	} catch (error) {
		if (mine !== session || id !== pollId) return;
		if (error instanceof Unauthorized) return askForToken(true);
		setStatus('unreachable', [error.message], 'error');
	}
	if (mine !== session || id !== pollId || !hasAuthentication()) return;
	clearTimeout(pollTimer);
	pollTimer = setTimeout(poll, POLL_MS);
}

// Reads bots on either bot tab; only the latest poll for this session and room may apply them.
async function loadBots(id = pollId, mine = session) {
	const matches = lastState.rooms.filter((room) => room.phase !== 'lobby');
	if (!matches.some((room) => room.roomId === botsRoomId)) {
		botsRoomId = (matches.find((room) => room.phase === 'playing') ?? matches[0])?.roomId ?? null;
	}
	if (currentView() !== 'bots' || !botsRoomId) {
		if (!botsRoomId) botsData = null;
		return;
	}
	const roomId = botsRoomId;
	const current = () => mine === session && id === pollId && roomId === botsRoomId
		&& currentView() === 'bots';
	try {
		const data = await api('GET', `/admin/api/bots?roomId=${encodeURIComponent(roomId)}`).then((r) => r.json());
		if (!current()) return;
		botsData = data;
	} catch (error) {
		if (!current()) return;
		if (error instanceof Unauthorized) throw error;
		botsData = null; // The room went back to the lobby or closed between the two requests.
	}
}

function setBotDifficulty(difficulty, bot, data = botsData) {
	if (!data) return;
	const { roomId, matchId } = data;
	const tier = t(`tier.${difficulty}`);
	act(bot ? t('done.oneBot', bot.displayName, tier) : t('done.allBots', tier, data.bots.length),
		() => api('POST', '/admin/api/bots/difficulty', { roomId, matchId, difficulty, ...(bot && { playerId: bot.playerId }) }));
}

// Runs a request from a button, shows a message for the result, and polls at once.
async function act(done, request) {
	const mine = session;
	try {
		await request();
		if (mine !== session) return;
		toast(done);
	} catch (error) {
		if (mine !== session) return;
		if (error instanceof Unauthorized) return askForToken(true);
		if (error.body?.matchId !== undefined && error.status === 409) {
			toast(t('matchMoved'), true);
			return poll();
		}
		toast(t('failed', error.message), true);
	}
	await poll();
}

// Reset and End name the match the card showed, so a confirmation that outlives that match
// gets a 409 instead of acting on the match that replaced it.
async function command(room, name) {
	const invite = room.playtest ? t('playtestRoom', room.inviteCode) : room.inviteCode;
	const mine = session;
	if (name === 'reset' && !await ask(t('confirm.resetTitle', invite), t('confirm.reset', room.connected), t('reset'))) return;
	if (name === 'end' && !await ask(t('confirm.endTitle', invite), t('confirm.end'), t('end'))) return;
	if (mine !== session) return;
	const body = { roomId: room.roomId, ...(name !== 'start' && room.matchId && { matchId: room.matchId }) };
	act(t(`done.${name}`, invite), () => api('POST', `/admin/api/match/${name}`, body));
}

// --- Drawing ------------------------------------------------------------------

function render() {
	if (!lastState) return;
	showOverview(lastState);
	showRooms(lastState.rooms);
	showBots(lastState);
	showMix(lastState);
	showPowerUps(lastState);
	showSkills(lastState);
	showSettings(lastState);
	showResults(lastState.recentResults ?? []);
	if (lastEvents) showEvents(lastEvents);
}

function showOverview(state) {
	const totals = state.totals ?? {};
	for (const name of ['rooms', 'humans', 'bots', 'alive', 'ghosts']) $(`total-${name}`).textContent = totals[name] ?? '–';
	$('total-phases').textContent = t('phaseCounts', totals.lobby ?? 0, totals.playing ?? 0, totals.finished ?? 0);
	$('rooms-count').textContent = totals.rooms ?? 0;
	const m = state.metrics ?? {};
	$('uptime').textContent = formatDuration(state.uptimeSeconds * 1000);
	$('connections').textContent = m.connections ?? '–';
	$('tick-time').textContent = m.tickDurationMs == null ? '–' : `${m.tickDurationMs.toFixed(2)} ms`;
	$('cpu').textContent = m.cpuPercent == null ? '–' : `${m.cpuPercent.toFixed(1)} %`;
	$('outgoing').textContent = m.outgoingBytesPerSecond == null ? '–' : formatRate(m.outgoingBytesPerSecond);
	$('memory').textContent = m.memoryRssBytes == null ? '–' : formatBytes(m.memoryRssBytes);
	$('memory-heap').textContent = m.memoryHeapUsedBytes == null ? '' : t('heapUsed', formatBytes(m.memoryHeapUsedBytes));
	$('reconnects').textContent = m.reconnects ?? '–';
	health($('tick-stat'), m.tickDurationMs, TICK_WARN_MS, TICK_BAD_MS);
	health($('cpu-stat'), m.cpuPercent, CPU_WARN, CPU_BAD);
	showMetricCharts(state.metricHistory);
}

function showMetricCharts(history) {
	const number = new Intl.NumberFormat(locale());
	showMetricChart($('tick-chart'), history, 1, 0.1, (value) => `${number.format(value)} ms`);
	showMetricChart($('outgoing-chart'), history, 2, 100, (value, scale) => {
		if (scale >= 1e6) return `${number.format(value / 1e6)} MB/s`;
		if (scale >= 1e3) return `${number.format(value / 1e3)} kB/s`;
		return `${number.format(value)} B/s`;
	});
}

function showMetricChart(chart, history, column, minimum, format) {
	const samples = history?.samples ?? [];
	const latest = samples.findLast((sample) => sample[column] != null);
	const grid = chart.querySelector('.chart-grid');
	const latestLabel = chart.querySelector('.chart-latest');
	const canvas = chart.querySelector('canvas');
	const context = canvas.getContext('2d');
	context.clearRect(0, 0, canvas.width, canvas.height);
	grid.hidden = latest === undefined;
	latestLabel.hidden = grid.hidden;
	latestLabel.textContent = '';
	chart.querySelector('.chart-empty').hidden = !grid.hidden;
	if (!latest) return;

	const peak = Math.max(minimum, ...samples.map((sample) => sample[column] ?? 0));
	const step = 10 ** Math.floor(Math.log10(peak / 2));
	const ceiling = Math.ceil(peak / (2 * step)) * 2 * step;
	const labels = grid.querySelectorAll('.chart-scale span');
	for (const [index, value] of [ceiling, ceiling / 2, 0].entries()) {
		labels[index].textContent = format(value, ceiling);
	}
	latestLabel.textContent = t('latestSample', format(latest[column], latest[column]));

	const startMs = history.endMs - history.windowMs;
	const inset = 5;
	const x = (atMs) => inset + (canvas.width - 2 * inset) * (atMs - startMs) / history.windowMs;
	const y = (value) => canvas.height - inset - (canvas.height - 2 * inset) * value / ceiling;
	const color = getComputedStyle(canvas).color;
	context.strokeStyle = color;
	context.lineWidth = 3;
	context.lineJoin = 'round';
	context.beginPath();
	let connected = false;
	for (const sample of samples) {
		const value = sample[column];
		if (value == null) {
			connected = false;
			continue;
		}
		if (connected) context.lineTo(x(sample[0]), y(value));
		else context.moveTo(x(sample[0]), y(value));
		connected = true;
	}
	context.stroke();
	context.fillStyle = color;
	context.beginPath();
	context.arc(x(latest[0]), y(latest[column]), 4, 0, 2 * Math.PI);
	context.fill();
}

function health(element, value, warn, bad) {
	element.classList.remove('ok', 'warn', 'bad');
	if (value != null) element.classList.add(value >= bad ? 'bad' : value >= warn ? 'warn' : 'ok');
}

function showRooms(rooms) {
	const cards = $('room-cards');
	const focused = document.activeElement?.closest('.view-match-events')?.id;
	cards.replaceChildren();
	for (const room of rooms) cards.append(roomCard(room));
	if (rooms.length === 0) cards.append(element('div', 'empty-state', t('noRooms')));
	if (focused) $(focused)?.focus({ preventScroll: true });
}

function roomCard(room) {
	const lobby = room.phase === 'lobby';
	const label = room.playtest ? t('playtestRoom', room.inviteCode) : room.inviteCode;
	const card = element('article', room.playtest ? 'panel room playtest' : 'panel room');

	const head = element('div', 'room-head');
	head.append(element('span', 'room-code', room.inviteCode));
	if (room.playtest) head.append(element('span', 'badge playtest', t('playtest')));
	head.append(element('span', `badge ${room.phase}`, t(`phase.${room.phase}`)));
	let time;
	if (lobby) time = room.playtest && room.countdownMs == null ? t('playtestWaiting') : formatCountdown(room.countdownMs);
	else if (room.phase === 'playing') time = t('timeLeft', formatDuration(room.remainingMs));
	else time = t('lasted', formatDuration(room.elapsedMs));
	head.append(element('span', 'room-time', time));
	card.append(head);

	const counts = lobby
		? [['humans', room.humans], ['connected', room.connected], ['ready', room.ready]]
		: [['humans', room.humans], ['connected', room.connected], ['bots', room.bots], ['alive', room.alive], ['ghosts', room.ghosts]];
	const list = element('dl', 'room-counts');
	for (const [key, value] of counts) {
		const item = document.createElement('div');
		item.append(element('dt', '', t(key)), element('dd', '', value));
		list.append(item);
	}
	card.append(list);

	if (room.result) card.append(element('p', 'room-result', t('resultText', formatWinner(room.result.winnerSquadId), room.result.reason)));

	const buttons = element('div', 'buttons');
	if (room.matchId) {
		const view = button(t('viewMatchEvents'), false, () => openMatchEvents(room), 'view-match-events');
		view.id = `view-match-events-${room.roomId}`;
		view.setAttribute('aria-haspopup', 'dialog');
		view.setAttribute('aria-label', t('matchEventsTitle', label));
		buttons.append(view);
		card.classList.add('has-match');
		card.addEventListener('click', (event) => {
			if (!event.target.closest('button')) openMatchEvents(room);
		});
	}
	buttons.append(
		button(t('start'), !lobby, () => command(room, 'start'), 'primary'),
		button(t('reset'), lobby || room.connected === 0, () => command(room, 'reset'), 'danger'),
		button(t('end'), room.phase !== 'playing', () => command(room, 'end'), 'danger'),
	);
	if (!lobby) {
		buttons.append(button(t('botsButton'), false, () => {
			if (botsRoomId !== room.roomId) {
				botsRoomId = room.roomId;
				botsData = null; // Hide the last room's bots until this room's arrive.
				render();
			}
			location.hash = 'bots';
		}, 'push'));
	}
	card.append(buttons);
	return card;
}

function showBots(state) {
	const matches = state.rooms.filter((room) => room.phase !== 'lobby');
	const options = matches.map((room) => [t('roomOption', room.playtest ? t('playtestRoom', room.inviteCode) : room.inviteCode, t(`phase.${room.phase}`)), room.roomId]);
	if (options.length === 0) options.push([t('noMatch'), '']);
	setOptions($('bots-room'), options, botsRoomId ?? '');
	$('bots-room').disabled = matches.length === 0;
	const data = botsData?.roomId === botsRoomId ? botsData : null;
	$('bots-empty').hidden = Boolean(data);
	$('bots-body').hidden = !data;
	$('bots-summary').textContent = '';
	if (!data) return;

	const playing = data.phase === 'playing';
	const hasBots = data.bots.length > 0;
	const counts = BOT_TIERS.map((tier) => [tier, data.bots.filter((bot) => bot.difficulty === tier).length]);
	const alive = data.bots.filter((bot) => bot.alive).length;
	const ghosts = data.bots.filter((bot) => bot.ghost);
	$('bots-summary').textContent = t('botsSummary', alive, data.bots.length, ghosts.length,
		counts.map(([tier, count]) => `${t(`tier.${tier}`)} ${count}`).join(' · '));
	const allSame = hasBots ? counts.find(([, count]) => count === data.bots.length)?.[0] : undefined;
	$('bulk-buttons').replaceChildren(...segmented(allSame, !playing || !hasBots, (tier) => setBotDifficulty(tier, undefined, data)).children);
	$('bulk-buttons').previousElementSibling.querySelector('p').textContent = !hasBots ? t('noBotsInMatch') : playing ? t('botsHelp') : t('matchOver');

	const status = $('bots-status').value || 'all';
	setOptions($('bots-status'), [[t('allBotStates'), 'all'], [t('aliveOnly'), 'alive'], [t('ghostOnly'), 'ghost']], status);
	setOptions($('bots-filter'), [[t('allTiers'), 'all'], ...BOT_TIERS.map((tier) => [t(`tier.${tier}`), tier])], botTierFilter);
	const search = $('bots-search').value.trim().toLowerCase();
	const shown = data.bots.filter((bot) => (botTierFilter === 'all' || bot.difficulty === botTierFilter)
		&& (status === 'all' || (status === 'alive' ? bot.alive : bot.ghost))
		&& (!search || bot.displayName.toLowerCase().includes(search)));
	const rows = $('bot-rows');
	rows.replaceChildren();
	for (const bot of shown) {
		// Squad IDs are long random numbers; the last four digits are enough to tell squads apart.
		const tr = row([bot.displayName, `…${String(bot.squadId).slice(-4)}`, '', bot.hp, bot.alive || bot.ghost ? `${bot.x}, ${bot.y}` : '–',
			bot.maxBombs, bot.blastRange, bot.speed]);
		if (bot.ghost) tr.cells[0].append(element('span', 'badge bot-ghost', t('ghostBot')));
		else if (!bot.alive) tr.className = 'down';
		tr.cells[1].title = bot.squadId;
		const control = segmented(bot.difficulty, !playing || (!bot.alive && !bot.ghost), (tier) => setBotDifficulty(tier, bot, data), 'small');
		tr.cells[2].append(control);
		for (const cell of [tr.cells[3], ...[...tr.cells].slice(5)]) cell.className = 'num';
		rows.append(tr);
	}
	if (shown.length === 0) rows.append(emptyRow(8, t(hasBots ? 'noBots' : 'noBotsInMatch')));
}

// Three buttons, one per bot tier, with the current tier pressed.
function segmented(current, disabled, onPick, size = '') {
	const group = element('div', `segmented ${size}`.trim());
	group.setAttribute('role', 'group');
	for (const tier of BOT_TIERS) {
		const item = button(t(`tier.${tier}`), disabled, () => { if (tier !== current) onPick(tier); });
		item.setAttribute('aria-pressed', String(tier === current));
		group.append(item);
	}
	return group;
}

// --- Bot mix ----------------------------------------------------------------

// Builds one row per tier: a slider and a number box that follow each other.
function buildMixRows(container, max, unit, onChange) {
	container.replaceChildren();
	for (const tier of BOT_TIERS) {
		const line = element('div', 'mix-row');
		const label = element('label', `tier ${tier}`, t(`tier.${tier}`));
		label.dataset.tier = tier;
		const slider = element('input');
		slider.type = 'range';
		slider.min = 0;
		slider.max = max;
		slider.setAttribute('aria-label', t(`tier.${tier}`));
		const box = element('input');
		box.type = 'number';
		box.min = 0;
		box.max = max;
		box.step = 1;
		box.name = tier;
		box.setAttribute('aria-label', t(`tier.${tier}`));
		slider.addEventListener('input', () => { box.value = slider.value; onChange(); });
		box.addEventListener('input', () => { slider.value = box.value; onChange(); });
		const field = element('span', 'with-unit');
		field.append(box, element('span', '', unit));
		line.append(label, slider, field, element('span', 'now'));
		container.append(line);
	}
}

function readMix(container) {
	return Object.fromEntries(BOT_TIERS.map((tier) => [tier, Math.max(0, Math.round(Number(container.querySelector(`input[name="${tier}"]`).value) || 0))]));
}

function writeMix(container, mix) {
	for (const tier of BOT_TIERS) {
		const box = container.querySelector(`input[name="${tier}"]`);
		box.value = mix[tier];
		box.closest('.mix-row').querySelector('input[type="range"]').value = mix[tier];
	}
}

const mixTotal = (mix) => BOT_TIERS.reduce((sum, tier) => sum + mix[tier], 0);
const mixText = (mix) => BOT_TIERS.map((tier) => `${t(`tier.${tier}`)} ${mix[tier]}`).join(' · ');

function tallyBots(bots) {
	return Object.fromEntries(BOT_TIERS.map((tier) => [tier, bots.filter((bot) => bot.difficulty === tier).length]));
}

// The same split the server makes from percentages: floor, then the largest remainders.
function countsFromPercent(count, mix) {
	const shares = BOT_TIERS.map((tier) => ({ tier, exact: count * mix[tier] / 100 }));
	for (const share of shares) share.count = Math.floor(share.exact);
	let left = count - shares.reduce((sum, share) => sum + share.count, 0);
	for (const share of [...shares].sort((a, b) => (b.exact - b.count) - (a.exact - a.count))) {
		if (left-- <= 0) break;
		share.count++;
	}
	return Object.fromEntries(shares.map(({ tier, count: tierCount }) => [tier, tierCount]));
}

function showMix(state) {
	// This match
	const data = botsData?.roomId === botsRoomId ? botsData : null;
	$('mix-now-body').hidden = !data;
	$('mix-now-empty').hidden = Boolean(data);
	if (data) {
		const total = data.bots.length;
		const current = tallyBots(data.bots);
		const rows = $('mix-now-rows');
		const matchId = data.matchId;
		const key = `${matchId} ${total}`;
		if (rows.dataset.key !== key || rows.dataset.language !== language) {
			const typed = rows.dataset.key === key ? readMix(rows) : null;
			rows.dataset.key = key;
			rows.dataset.language = language;
			buildMixRows(rows, total, t('unitBots'), updateMixNow);
			writeMix(rows, typed ?? current);
		}
		// Keep the count form in sync with individual edits until the operator starts a draft.
		if (mixNowFilledFor !== matchId) {
			mixNowFilledFor = matchId;
			delete rows.dataset.draft;
			delete rows.dataset.counts;
		}
		const counts = JSON.stringify(current);
		if (!rows.dataset.draft && rows.dataset.counts !== counts) writeMix(rows, current);
		rows.dataset.counts = counts;
		for (const line of rows.children) line.querySelector('.now').textContent = t('mixNowCount', current[line.firstChild.dataset.tier]);
		const playing = data.phase === 'playing';
		const hasBots = total > 0;
		$('mix-now-help').textContent = !hasBots ? t('noBotsInMatch') : playing ? t('mixNowHelp') : t('mixNowOver');
		for (const control of $('mix-now').querySelectorAll('#mix-now-body input, #mix-now-body button')) control.disabled = !playing || !hasBots;
		updateMixNow();
	}

	// Next match
	const next = state.nextMatchSettings.botMix;
	const nextRows = $('mix-next-rows');
	if (nextRows.dataset.language !== language) {
		const typed = nextRows.childElementCount ? readMix(nextRows) : null;
		nextRows.dataset.language = language;
		buildMixRows(nextRows, 100, '%', updateMixNext);
		if (typed) writeMix(nextRows, typed);
		else shownMix = undefined;
	}
	if (JSON.stringify(next) !== JSON.stringify(shownMix)) fillMixNext(next);
	updateMixNext();
}

function fillMixNext(mix) {
	shownMix = mix;
	document.querySelector(`input[name="mix-mode"][value="${mix ? 'custom' : 'default'}"]`).checked = true;
	writeMix($('mix-next-rows'), mix ?? { beginner: 40, regular: 50, advanced: 10 });
}

function updateMixNow() {
	const needed = botsData?.bots.length ?? 0;
	const total = mixTotal(readMix($('mix-now-rows')));
	const line = $('mix-now-total');
	line.replaceChildren(element('span', '', t('mixTotal')), element('span', '', t('mixTotalBots', total, needed)));
	line.className = `mix-total ${total === needed ? 'ok' : 'bad'}`;
}

function updateMixNext() {
	const custom = document.querySelector('input[name="mix-mode"][value="custom"]').checked;
	$('mix-next-custom').hidden = !custom;
	const mix = readMix($('mix-next-rows'));
	const total = mixTotal(mix);
	const next = lastState?.nextMatchSettings;
	const previewBots = next ? (next.botFillEnabled ? next.maxBots : 0) : 98;
	const line = $('mix-next-total');
	line.replaceChildren(element('span', '', t('mixTotalPercent', total)),
		element('span', 'muted', total === 100 ? t('mixPreview', previewBots, mixText(countsFromPercent(previewBots, mix))) : ''));
	line.className = `mix-total ${total === 100 ? 'ok' : 'bad'}`;
}

function applyMixNow(event) {
	event.preventDefault();
	const mix = readMix($('mix-now-rows'));
	const needed = botsData?.bots.length ?? 0;
	if (mixTotal(mix) !== needed) return toast(t('mixNeedTotal', needed), true);
	if (!botsData || botsData.roomId !== botsRoomId || !mixNowFilledFor) return;
	const { roomId } = botsData;
	const matchId = mixNowFilledFor; // The match these form values were filled for.
	const mine = session;
	act(t('done.mix', mixText(mix)), async () => {
		await api('POST', '/admin/api/bots/mix', { roomId, matchId, ...mix });
		if (mine === session && mixNowFilledFor === matchId) mixNowFilledFor = null;
	});
}

function saveMixNext(event) {
	event.preventDefault();
	const custom = document.querySelector('input[name="mix-mode"][value="custom"]').checked;
	const mix = custom ? readMix($('mix-next-rows')) : null;
	if (mix && mixTotal(mix) !== 100) return toast(t('mixNeedHundred'), true);
	act(t('done.mixNext'), () => api('POST', '/admin/api/config', { botMix: mix }));
}

// --- Power-ups ---------------------------------------------------------------

function buildPowerUpList(container) {
	if (container.childElementCount === POWER_UP_SPECS.length && container.dataset.language === language) return;
	const existing = container.childElementCount === POWER_UP_SPECS.length ? powerUpFormValues() : null;
	container.dataset.language = language;
	container.replaceChildren();
	for (const spec of POWER_UP_SPECS) {
		const rowItem = element('div', 'powerup-row');
		rowItem.id = `powerup-row-${spec.key}`;
		rowItem.dataset.kind = spec.key;

		const info = element('div', 'powerup-info');
		const head = element('div', 'powerup-head');
		const name = element('label', 'powerup-name', t(`powerUp.${spec.key}`));
		name.htmlFor = `powerup-${spec.key}`;
		head.append(name);
		if (spec.rare) head.append(element('span', 'badge rare', t('powerUpRare')));
		info.append(head, element('span', 'powerup-desc muted', t(`powerUpDesc.${spec.key}`)));

		const control = element('div', 'powerup-control');
		const share = element('span', 'powerup-share');
		share.id = `powerup-share-${spec.key}`;
		const toggle = element('label', 'switch');
		const input = document.createElement('input');
		input.id = `powerup-${spec.key}`;
		input.name = spec.key;
		input.type = 'checkbox';
		input.checked = existing ? existing[spec.key] : true;
		const slider = element('span');
		slider.setAttribute('aria-hidden', 'true');
		toggle.append(input, slider);
		control.append(share, toggle);

		rowItem.append(info, control);
		container.append(rowItem);
	}
}

// --- Class skills (#430) --------------------------------------------------------

// The fields of each class, in the order the form shows them. Times are kept in ms and shown in seconds.
const SKILL_FIELDS = [
	['hothead', ['selfDestructDelayMs', 'selfDestructRange', 'selfDestructHearts', 'selfDestructShape', 'selfDestructCooldownMs']],
	['nugget', ['headThrowDistance', 'headThrowFlightMs', 'headThrowCooldownMs']],
	['pot', ['lidDownMs', 'lidBounceRange', 'lidDownCooldownMs', 'lidDownMissCooldownMs']],
	['mushy', ['parasiteReach', 'parasiteMs', 'parasiteCooldownMs', 'parasiteViewTiles']],
	['magnet', ['catchReach', 'catchMax', 'catchHoldMs', 'catchCooldownMs']],
];
const SKILL_SHAPES = ['diamond', 'square', 'spread'];
let shownSkills = null; // The nextMatchSettings.skills the Skills form was last filled from.
let skillSavesInFlight = 0;

const isSkillTime = (key) => key.endsWith('Ms');

function skillUnit(key) {
	if (isSkillTime(key)) return t('seconds');
	if (key === 'selfDestructHearts') return t('unitHearts');
	if (key === 'catchMax') return t('unitBombs');
	return t('unitTiles');
}

function buildSkillList(container, limits) {
	if (container.childElementCount === SKILL_FIELDS.length && container.dataset.language === language) return;
	const existing = container.childElementCount === SKILL_FIELDS.length ? skillFormValues() : null;
	container.dataset.language = language;
	container.replaceChildren();
	for (const [name, keys] of SKILL_FIELDS) {
		const group = element('fieldset', 'skill-group');
		group.append(element('legend', null, t(`skillClass.${name}`)));
		for (const key of keys) {
			const field = element('div', 'field');
			const label = element('label', null, t(`skill.${key}`));
			label.htmlFor = `skill-${key}`;
			let input;
			if (key === 'selfDestructShape') {
				input = document.createElement('select');
				for (const shape of SKILL_SHAPES) {
					const option = element('option', null, t(`shape.${shape}`));
					option.value = shape;
					input.append(option);
				}
				field.append(label, input);
			} else {
				input = document.createElement('input');
				input.type = 'number';
				input.required = true;
				const limit = limits?.[key];
				const scale = isSkillTime(key) ? 1000 : 1;
				if (limit) {
					input.min = String(limit.min / scale);
					input.max = String(limit.max / scale);
				}
				input.step = isSkillTime(key) ? '0.05' : '1';
				const withUnit = element('span', 'with-unit');
				withUnit.append(input, element('span', null, skillUnit(key)));
				field.append(label, withUnit);
			}
			input.id = `skill-${key}`;
			input.name = key;
			group.append(field);
		}
		container.append(group);
	}
	if (existing) setSkillControls(existing);
}

function setSkillControls(values) {
	for (const [key, value] of Object.entries(values)) {
		const input = $(`skill-${key}`);
		if (!input) continue;
		input.value = typeof value === 'number' && isSkillTime(key) ? String(value / 1000) : String(value);
	}
}

function skillFormValues() {
	const values = {};
	for (const [, keys] of SKILL_FIELDS) {
		for (const key of keys) {
			const input = $(`skill-${key}`);
			if (!input) continue;
			if (key === 'selfDestructShape') {
				values[key] = input.value;
			} else {
				const raw = input.value.trim();
				values[key] = raw === '' ? NaN : Math.round(Number(raw) * (isSkillTime(key) ? 1000 : 1));
			}
		}
	}
	return values;
}

function skillProblem(values) {
	const limits = lastState?.skillLimits ?? {};
	for (const [key, value] of Object.entries(values)) {
		const limit = limits[key];
		if (!limit) continue;
		if (!Number.isSafeInteger(value) || value < limit.min || value > limit.max) {
			const scale = isSkillTime(key) ? 1000 : 1;
			return t('skillsOutOfRange', t(`skill.${key}`), limit.min / scale, limit.max / scale);
		}
	}
	return '';
}

function renderSkillsState() {
	if (!shownSkills) return;
	const values = skillFormValues();
	for (const [key, value] of Object.entries(values)) {
		$(`skill-${key}`)?.classList.toggle('changed', !Object.is(value, shownSkills[key]));
	}
	const problem = skillProblem(values);
	$('skills-note').textContent = problem;
	$('skills-note').className = problem ? 'form-note warn' : 'form-note muted';
	$('skills-save').disabled = skillSavesInFlight > 0;
}

function skillsEdited() {
	if (!shownSkills) return false;
	return Object.entries(skillFormValues()).some(([key, value]) => !Object.is(value, shownSkills[key]));
}

function showSkills(state) {
	const next = state.nextMatchSettings?.skills;
	if (!next) return;
	buildSkillList($('skills-list'), state.skillLimits);
	// Keep what someone is typing; otherwise follow the server.
	if (!shownSkills || (!skillsEdited() && skillSavesInFlight === 0)) setSkillControls(next);
	shownSkills = next;
	renderSkillsState();
}

function saveSkills(event) {
	event.preventDefault();
	if (!shownSkills || skillSavesInFlight > 0) return;
	const values = skillFormValues();
	const problem = skillProblem(values);
	if (problem) return renderSkillsState();
	const changed = Object.fromEntries(Object.entries(values).filter(([key, value]) => !Object.is(value, shownSkills[key])));
	if (Object.keys(changed).length === 0) return;
	skillSavesInFlight++;
	renderSkillsState();
	const mine = session;
	act(t('done.skills'), async () => {
		try {
			const response = await api('POST', '/admin/api/config', { skills: changed });
			const saved = await response?.json?.();
			if (mine === session && saved?.nextMatchSettings?.skills) {
				shownSkills = saved.nextMatchSettings.skills;
				setSkillControls(shownSkills);
			}
		} finally {
			if (mine === session) {
				skillSavesInFlight = Math.max(0, skillSavesInFlight - 1);
				renderSkillsState();
			}
		}
	});
}

function skillDefaults() {
	const limits = lastState?.skillLimits;
	if (!limits) return;
	setSkillControls({ ...Object.fromEntries(Object.entries(limits).map(([key, limit]) => [key, limit.default])),
		selfDestructShape: 'diamond' });
	renderSkillsState();
}

function showPowerUps(state) {
	buildPowerUpList($('powerups-list'));
	const next = editablePowerUps(state.nextMatchSettings);
	syncPowerUpsForm(next);

	const matches = state.rooms.filter((room) => room.settings);
	if (!matches.some((room) => room.roomId === powerUpsRoomId)) {
		powerUpsRoomId = (matches.find((room) => room.phase === 'playing') ?? matches[0])?.roomId ?? null;
	}
	const select = $('powerups-room');
	const options = matches.map((room) => [t('roomOption', room.playtest ? t('playtestRoom', room.inviteCode) : room.inviteCode, t(`phase.${room.phase}`)), room.roomId]);
	if (options.length === 0) options.push([t('noMatch'), '']);
	setOptions(select, options, powerUpsRoomId ?? '');
	select.disabled = matches.length === 0;
	const currentSettings = matches.find((room) => room.roomId === powerUpsRoomId)?.settings;
	const current = currentSettings ? editablePowerUps(currentSettings) : null;

	const rows = $('powerups-rows');
	rows.replaceChildren();
	for (const spec of POWER_UP_SPECS) {
		const differs = Boolean(current) && current[spec.key] !== next[spec.key];
		const tr = row([
			t(`powerUp.${spec.key}`),
			current ? (current[spec.key] ? t('on') : t('off')) : '–',
			next[spec.key] ? t('on') : t('off'),
		]);
		if (differs) tr.cells[1].className = 'differs';
		rows.append(tr);
	}
}

function editablePowerUps(next) {
	return Object.fromEntries(POWER_UP_SPECS.map((spec) => [spec.key, next?.enabledPowerUps?.[spec.key] !== false]));
}

function setPowerUpControl(kind, enabled) {
	const input = $(`powerup-${kind}`);
	if (input) input.checked = enabled;
}

function powerUpFormValues() {
	return Object.fromEntries(POWER_UP_SPECS.map((spec) => [spec.key, Boolean($(`powerup-${spec.key}`)?.checked)]));
}

function recordPowerUpEdits(values) {
	if (!lastPowerUpValues) {
		lastPowerUpValues = values;
		return;
	}
	for (const [kind, value] of Object.entries(values)) {
		if (!Object.is(value, lastPowerUpValues[kind])) {
			editedPowerUps.add(kind);
			powerUpEditSeq[kind] = (powerUpEditSeq[kind] ?? 0) + 1;
		}
		if (shownPowerUps && !inFlightPowerUps[kind] && Object.is(value, shownPowerUps[kind])) {
			editedPowerUps.delete(kind);
		}
	}
	lastPowerUpValues = values;
}

function formatPowerUpPercent(share) {
	const pct = Math.round(share * 1000) / 10;
	return `${Number.isInteger(pct) ? pct : pct.toFixed(1)}%`;
}

function powerUpDropShare() {
	const share = lastState?.nextMatchSettings?.powerUpShare;
	return typeof share === 'number' && Number.isFinite(share) ? share : null;
}

function formatPowerUpShare(weight, totalWeight) {
	if (totalWeight <= 0) return '–';
	const pct = weight * 100 / totalWeight;
	return `${Number.isInteger(pct) ? pct : pct.toFixed(1)}%`;
}

function renderPowerUpsState(values) {
	if (!shownPowerUps) return;
	const dropShare = powerUpDropShare();
	const help = $('powerups-help');
	if (help) {
		help.textContent = dropShare === 0
			? t('powerUpsHelpZero')
			: t('powerUpsHelp', formatPowerUpPercent(dropShare ?? 0.8));
	}
	const enabledCount = POWER_UP_SPECS.filter((spec) => values[spec.key]).length;
	const totalWeight = POWER_UP_SPECS.reduce((sum, spec) => sum + (values[spec.key] ? spec.weight : 0), 0);
	$('powerups-count').textContent = t('powerUpsEnabledCount', enabledCount, POWER_UP_SPECS.length);
	for (const spec of POWER_UP_SPECS) {
		const enabled = values[spec.key];
		$(`powerup-${spec.key}`)?.classList.toggle('changed', enabled !== shownPowerUps[spec.key]);
		$(`powerup-row-${spec.key}`)?.classList.toggle('off', !enabled);
		const share = $(`powerup-share-${spec.key}`);
		if (share) {
			const pct = enabled ? formatPowerUpShare(spec.weight, totalWeight) : '–';
			share.textContent = pct;
			share.title = enabled ? t('powerUpShareTitle', pct) : '';
		}
	}
	$('powerups-enable-all').disabled = enabledCount === POWER_UP_SPECS.length;
	$('powerups-disable-all').disabled = enabledCount === 0;
	const saveButton = $('powerups-save');
	if (saveButton) saveButton.disabled = powerUpSavesInFlight > 0;
	const note = $('powerups-note');
	if (dropShare === 0) {
		note.textContent = t('powerUpsZeroDropNote');
		note.className = 'form-note warn';
	} else if (enabledCount === 0) {
		note.textContent = t('powerUpsAllOffNote');
		note.className = 'form-note warn';
	} else {
		note.textContent = '';
		note.className = 'form-note muted';
	}
}

function fillPowerUpsForm(next) {
	shownPowerUps = next;
	editedPowerUps.clear();
	for (const [kind, value] of Object.entries(next)) setPowerUpControl(kind, value);
	lastPowerUpValues = powerUpFormValues();
	renderPowerUpsState(lastPowerUpValues);
}

function syncPowerUpsForm(next, submitted = null, submittedSeq = null) {
	if (!shownPowerUps) return fillPowerUpsForm(next);
	const values = powerUpFormValues();
	recordPowerUpEdits(values);
	for (const [kind, value] of Object.entries(next)) {
		const isSubmitted = Boolean(submitted && Object.hasOwn(submitted, kind));
		if (isSubmitted) {
			const editedAfterSubmit = !Object.is(values[kind], submitted[kind])
				|| Boolean(submittedSeq && (powerUpEditSeq[kind] ?? 0) !== (submittedSeq[kind] ?? 0));
			if (!editedAfterSubmit) {
				setPowerUpControl(kind, value);
				if (!inFlightPowerUps[kind]) editedPowerUps.delete(kind);
			}
		} else if (!editedPowerUps.has(kind) && !inFlightPowerUps[kind] && !Object.is(value, shownPowerUps[kind])) {
			setPowerUpControl(kind, value);
		}
	}
	shownPowerUps = next;
	lastPowerUpValues = powerUpFormValues();
	for (const [kind, value] of Object.entries(lastPowerUpValues)) {
		if (!inFlightPowerUps[kind] && Object.is(value, shownPowerUps[kind])) editedPowerUps.delete(kind);
	}
	renderPowerUpsState(lastPowerUpValues);
}

function markPowerUpsChanged() {
	if (!shownPowerUps) return;
	const values = powerUpFormValues();
	recordPowerUpEdits(values);
	renderPowerUpsState(values);
}

function setAllPowerUps(enabled) {
	if (!shownPowerUps) return;
	for (const spec of POWER_UP_SPECS) setPowerUpControl(spec.key, enabled);
	markPowerUpsChanged();
}

function savePowerUps(event) {
	event.preventDefault();
	if (!shownPowerUps || powerUpSavesInFlight > 0) return;
	const values = powerUpFormValues();
	recordPowerUpEdits(values);
	const changed = {};
	for (const [kind, value] of Object.entries(values)) {
		if (value !== shownPowerUps[kind]) changed[kind] = value;
	}
	if (Object.keys(changed).length === 0) return;
	const submittedSeq = {};
	for (const kind of Object.keys(changed)) {
		submittedSeq[kind] = powerUpEditSeq[kind] ?? 0;
		inFlightPowerUps[kind] = (inFlightPowerUps[kind] ?? 0) + 1;
	}
	powerUpSavesInFlight++;
	renderPowerUpsState(values);
	const mine = session;
	act(t('done.powerUps'), async () => {
		let saved;
		let failed = false;
		try {
			const response = await api('POST', '/admin/api/config', { enabledPowerUps: changed });
			saved = await response?.json?.();
		} catch (error) {
			failed = true;
			throw error;
		} finally {
			if (mine === session) {
				powerUpSavesInFlight = Math.max(0, powerUpSavesInFlight - 1);
				for (const kind of Object.keys(changed)) {
					if ((inFlightPowerUps[kind] ?? 0) <= 1) delete inFlightPowerUps[kind];
					else inFlightPowerUps[kind]--;
				}
				if (failed) markPowerUpsChanged();
			}
		}
		if (mine !== session) return;
		if (saved?.nextMatchSettings) {
			syncPowerUpsForm(editablePowerUps(saved.nextMatchSettings), changed, submittedSeq);
		} else if (shownPowerUps) {
			syncPowerUpsForm({ ...shownPowerUps, ...changed }, changed, submittedSeq);
		}
	});
}

// The form edits ghost, bot-fill and collapse settings; the bot mix for the next match is on the Bots tab.
// Each poll updates only fields the user has not edited locally, so an unrelated update never discards a draft.
// The table beside it compares one match's settings with the next.
function showSettings(state) {
	const next = state.nextMatchSettings;
	syncSettingsForm(editableSettings(next));

	const matches = state.rooms.filter((room) => room.settings);
	if (!matches.some((room) => room.roomId === settingsRoomId)) {
		settingsRoomId = (matches.find((room) => room.phase === 'playing') ?? matches[0])?.roomId ?? null;
	}
	const select = $('settings-room');
	const options = matches.map((room) => [t('roomOption', room.playtest ? t('playtestRoom', room.inviteCode) : room.inviteCode, t(`phase.${room.phase}`)), room.roomId]);
	if (options.length === 0) options.push([t('noMatch'), '']);
	setOptions(select, options, settingsRoomId ?? '');
	select.disabled = matches.length === 0;
	const current = matches.find((room) => room.roomId === settingsRoomId)?.settings;

	const rows = $('settings-rows');
	rows.replaceChildren();
	const names = Object.keys(next);
	if (current?.movement && !next.movement) names.push('movement');
	for (const name of names) {
		const value = next[name];
		const differs = Boolean(current) && JSON.stringify(current[name]) !== JSON.stringify(value);
		const tr = row([t(`setting.${name}`), current ? formatSetting(name, current[name]) : '–', formatSetting(name, value)]);
		if (differs) tr.cells[1].className = 'differs';
		rows.append(tr);
	}
}

function editableSettings(next) {
	const free = next.movement;
	return {
		movementFree: Boolean(free),
		hurtRadius: free?.hurtRadius ?? 12,
		colliderRadius: free?.colliderRadius ?? 90,
		nudgeReach: free?.nudgeReach ?? 90,
		ghostsEnabled: next.ghostsEnabled,
		ghostBombCooldownMs: next.ghostBombCooldownMs,
		botFillEnabled: next.botFillEnabled,
		maxBots: next.maxBots,
		collapseStartMs: next.collapseStartMs,
		collapseIntervalMs: next.collapseIntervalMs,
	};
}

function setSettingControl(name, value) {
	if (name === 'movementFree') $('movement-free').checked = value;
	else if (name === 'hurtRadius') $('hurt-radius').value = value;
	else if (name === 'colliderRadius') $('collider-radius').value = value;
	else if (name === 'nudgeReach') $('nudge-reach').value = value;
	else if (name === 'ghostsEnabled') $('ghosts-enabled').checked = value;
	else if (name === 'ghostBombCooldownMs') $('ghost-cooldown').value = value / 1000;
	else if (name === 'botFillEnabled') $('bot-fill-enabled').checked = value;
	else if (name === 'maxBots') $('max-bots').value = value;
	else if (name === 'collapseStartMs') {
		$('collapse-minutes').value = Math.floor(value / 60000);
		$('collapse-seconds').value = (value % 60000) / 1000;
	} else if (name === 'collapseIntervalMs') $('collapse-interval').value = value / 1000;
}

function recordSettingEdits(values) {
	if (!lastSettingValues) {
		lastSettingValues = values;
		return;
	}
	for (const [name, value] of Object.entries(values)) {
		if (!Object.is(value, lastSettingValues[name])) {
			editedSettings.add(name);
			settingEditSeq[name] = (settingEditSeq[name] ?? 0) + 1;
		}
		if (shownSettings && !inFlightSettings[name] && Object.is(value, shownSettings[name])) {
			editedSettings.delete(name);
		}
	}
	lastSettingValues = values;
}

function renderSettingsState(values) {
	if (!shownSettings) return;
	$('movement-free').classList.toggle('changed', values.movementFree !== shownSettings.movementFree);
	for (const [id, key] of [['hurt-radius', 'hurtRadius'], ['collider-radius', 'colliderRadius'], ['nudge-reach', 'nudgeReach']]) {
		$(id).disabled = !values.movementFree;
		$(id).classList.toggle('changed', values.movementFree && values[key] !== shownSettings[key]);
	}
	$('ghosts-enabled').classList.toggle('changed', values.ghostsEnabled !== shownSettings.ghostsEnabled);
	$('ghost-cooldown').classList.toggle('changed', values.ghostBombCooldownMs !== shownSettings.ghostBombCooldownMs);
	$('bot-fill-enabled').classList.toggle('changed', values.botFillEnabled !== shownSettings.botFillEnabled);
	$('max-bots').classList.toggle('changed', values.maxBots !== shownSettings.maxBots);
	for (const id of ['collapse-minutes', 'collapse-seconds']) {
		$(id).classList.toggle('changed', values.collapseStartMs !== shownSettings.collapseStartMs);
	}
	$('collapse-interval').classList.toggle('changed', values.collapseIntervalMs !== shownSettings.collapseIntervalMs);
	updateCollapseSummary(values);
}

function withMovementDefaults(next) {
	return {
		movementFree: false,
		hurtRadius: 12,
		colliderRadius: 90,
		nudgeReach: 90,
		...next,
	};
}

function fillSettingsForm(next) {
	shownSettings = withMovementDefaults(next);
	editedSettings.clear();
	for (const [name, value] of Object.entries(shownSettings)) setSettingControl(name, value);
	lastSettingValues = settingsFormValues();
	renderSettingsState(lastSettingValues);
}

function syncSettingsForm(next, submitted = null, submittedSeq = null) {
	next = withMovementDefaults(next);
	if (!shownSettings) return fillSettingsForm(next);
	const values = settingsFormValues();
	recordSettingEdits(values);
	for (const [name, value] of Object.entries(next)) {
		const isSubmitted = Boolean(submitted && Object.hasOwn(submitted, name));
		if (isSubmitted) {
			const editedAfterSubmit = !Object.is(values[name], submitted[name])
				|| Boolean(submittedSeq && (settingEditSeq[name] ?? 0) !== (submittedSeq[name] ?? 0));
			if (!editedAfterSubmit) {
				setSettingControl(name, value);
				if (!inFlightSettings[name]) editedSettings.delete(name);
			}
		} else if (!editedSettings.has(name) && !inFlightSettings[name] && !Object.is(value, shownSettings[name])) {
			setSettingControl(name, value);
		}
	}
	shownSettings = next;
	lastSettingValues = settingsFormValues();
	for (const [name, value] of Object.entries(lastSettingValues)) {
		if (!inFlightSettings[name] && Object.is(value, shownSettings[name])) editedSettings.delete(name);
	}
	renderSettingsState(lastSettingValues);
}

function readCollapseStartMs() {
	const minutes = $('collapse-minutes').value;
	const seconds = $('collapse-seconds').value;
	if (minutes === '' || seconds === '') return NaN;
	const min = Number(minutes), sec = Number(seconds);
	if (!Number.isSafeInteger(min) || min < 0 || !Number.isFinite(sec) || sec < 0 || sec > 59.999) return NaN;
	return min * 60000 + Math.round(sec * 1000);
}

function readIntInput(id) {
	const raw = String($(id).value).trim();
	return raw === '' ? NaN : Number(raw);
}

function settingsFormValues() {
	const maxBotsRaw = String($('max-bots').value).trim();
	const collapseIntervalRaw = String($('collapse-interval').value).trim();
	return {
		movementFree: $('movement-free').checked,
		hurtRadius: readIntInput('hurt-radius'),
		colliderRadius: readIntInput('collider-radius'),
		nudgeReach: readIntInput('nudge-reach'),
		ghostsEnabled: $('ghosts-enabled').checked,
		ghostBombCooldownMs: Math.round(Number($('ghost-cooldown').value) * 1000),
		botFillEnabled: $('bot-fill-enabled').checked,
		maxBots: maxBotsRaw === '' ? NaN : Number(maxBotsRaw),
		collapseStartMs: readCollapseStartMs(),
		collapseIntervalMs: collapseIntervalRaw === '' ? NaN : Math.round(Number(collapseIntervalRaw) * 1000),
	};
}

function collapseLastWaveAtMs({ collapseStartMs, collapseIntervalMs }) {
	return collapseStartMs + (COLLAPSE_WAVE_COUNT - 1) * collapseIntervalMs;
}

function settingsMatchDurationMs() {
	return lastState?.nextMatchSettings?.matchDurationMs ?? shownSettings?.matchDurationMs;
}

// Saving and previewing use the same limits, including all nine timing slots
// even when a small map only uses some of them.
function collapseError(values, duration) {
	const { collapseStartMs, collapseIntervalMs } = values;
	if (!Number.isSafeInteger(collapseStartMs)) return t('invalidCollapseTime');
	if (collapseStartMs < COLLAPSE_WARNING_MS ||
		!Number.isSafeInteger(collapseIntervalMs) || collapseIntervalMs < COLLAPSE_WARNING_MS) {
		return t('collapseMinSeconds', COLLAPSE_WARNING_MS / 1000);
	}
	const last = collapseLastWaveAtMs(values);
	if (Number.isSafeInteger(duration) && last > duration) {
		return t('collapseExceedsMatch', formatPreciseDuration(last), formatPreciseDuration(duration));
	}
	return null;
}

function previewWaves({ collapseStartMs, collapseIntervalMs }, duration) {
	// Older servers only report the configured start and interval.
	const offsets = lastState?.collapseWaveOffsets ?? Array.from({ length: COLLAPSE_WAVE_COUNT }, (_, i) => i);
	return offsets.map(offset => {
		const atMs = collapseStartMs + offset * collapseIntervalMs;
		return { atMs, warningMs: atMs - COLLAPSE_WARNING_MS, remainingMs: duration - atMs };
	});
}

function renderWaveTable(waves) {
	const body = $('collapse-waves');
	$('collapse-preview').hidden = waves.length === 0;
	// Preserve scroll position and avoid replacing identical rows on each poll.
	const key = JSON.stringify(waves);
	if (body.dataset.schedule === key) return;
	body.dataset.schedule = key;
	body.replaceChildren(...waves.map((wave, index) => row([
		index + 1,
		formatPreciseDuration(wave.warningMs),
		formatPreciseDuration(wave.atMs),
		formatPreciseDuration(wave.remainingMs),
	])));
}

function updateCollapseSummary(values = settingsFormValues()) {
	const summary = $('collapse-summary');
	const duration = settingsMatchDurationMs();
	const available = shownSettings && Number.isSafeInteger(duration);
	const error = available ? collapseError(values, duration) : null;
	const waves = available && !error ? previewWaves(values, duration) : [];
	renderWaveTable(waves);
	const last = waves.at(-1);
	const text = !available ? '' : error ?? (last
		? t('collapseSummary', waves.length, formatPreciseDuration(last.warningMs),
			formatPreciseDuration(last.atMs), formatPreciseDuration(duration))
		: t('noWaves'));
	if (summary.textContent !== text) summary.textContent = text;
	summary.className = error ? 'form-note bad' : 'form-note muted';
}

function markChanged() {
	if (!shownSettings) return;
	const values = settingsFormValues();
	recordSettingEdits(values);
	renderSettingsState(values);
}

function saveSettings(event) {
	event.preventDefault();
	if (!shownSettings) return;
	const values = settingsFormValues();
	recordSettingEdits(values);
	const changed = {};
	const movementKeys = new Set(['movementFree', 'hurtRadius', 'colliderRadius', 'nudgeReach']);
	const tracked = {};
	for (const [name, value] of Object.entries(values)) {
		if (value !== shownSettings[name]) {
			tracked[name] = value;
			if (!movementKeys.has(name)) changed[name] = value;
		}
	}
	const movementChanged = Object.keys(tracked).some((name) => movementKeys.has(name));
	if (movementChanged) {
		if (values.movementFree) {
			if (!Number.isSafeInteger(values.hurtRadius) || values.hurtRadius < 0 || values.hurtRadius > 120
				|| !Number.isSafeInteger(values.colliderRadius) || values.colliderRadius < 1 || values.colliderRadius > 120
				|| !Number.isSafeInteger(values.nudgeReach) || values.nudgeReach < 0 || values.nudgeReach > 120) {
				return toast(t('invalidMovement'), true);
			}
			const base = lastState?.nextMatchSettings?.movement;
			changed.movement = {
				mode: 'free',
				maxUnitsPerTick: base?.maxUnitsPerTick ?? 144,
				colliderRadius: values.colliderRadius,
				nudgeReach: values.nudgeReach,
				move2Fallback: base?.move2Fallback ?? true,
				hurtRadius: values.hurtRadius,
			};
		} else {
			changed.movement = null;
		}
	}
	if (Object.keys(changed).length === 0) return;
	if (Object.hasOwn(changed, 'collapseStartMs') || Object.hasOwn(changed, 'collapseIntervalMs')) {
		const error = collapseError(values, settingsMatchDurationMs());
		if (error) return toast(error, true);
	}
	const submittedSeq = {};
	for (const name of Object.keys(tracked)) {
		submittedSeq[name] = settingEditSeq[name] ?? 0;
		inFlightSettings[name] = (inFlightSettings[name] ?? 0) + 1;
	}
	const mine = session;
	act(t('done.save'), async () => {
		let saved;
		let failed = false;
		try {
			const response = await api('POST', '/admin/api/config', changed);
			saved = await response?.json?.();
		} catch (error) {
			failed = true;
			throw error;
		} finally {
			if (mine === session) {
				for (const name of Object.keys(tracked)) {
					if ((inFlightSettings[name] ?? 0) <= 1) delete inFlightSettings[name];
					else inFlightSettings[name]--;
				}
				if (failed) markChanged();
			}
		}
		if (mine !== session) return;
		if (saved?.nextMatchSettings) {
			syncSettingsForm(editableSettings(saved.nextMatchSettings), tracked, submittedSeq);
		} else if (shownSettings) {
			syncSettingsForm({ ...shownSettings, ...tracked }, tracked, submittedSeq);
		}
	});
}

function showEvents(events) {
	for (const event of events) eventTypes.add(event.type);
	const options = [['noHits', t('filter.noHits')], ['all', t('filter.all')],
		...[...eventTypes].sort().map((type) => [`type:${type}`, t('filter.type', type)])].map(([value, text]) => [text, value]);
	setOptions($('event-filter'), options, eventFilter);

	const shown = events.filter((event) => {
		if (eventFilter === 'all') return true;
		if (eventFilter === 'noHits') return event.type !== 'hit';
		return `type:${event.type}` === eventFilter;
	}).slice(-EVENTS_SHOWN).reverse();
	showEventRows($('event-rows'), shown, { showRoom: true });
}

function showEventRows(rows, events, { showRoom = false, empty = 'noEvents' } = {}) {
	rows.replaceChildren();
	for (const event of events) {
		const { type, at, roomId, matchId, tick, ...details } = event;
		const text = Object.entries(details)
			.map(([key, value]) => `${key}=${value !== null && typeof value === 'object' ? JSON.stringify(value) : value}`)
			.join('  ');
		const cells = [formatTime(at)];
		if (showRoom) cells.push(inviteCodes.get(roomId) ?? roomId?.slice(0, 8) ?? '–');
		const tr = row([...cells, '', text]);
		tr.cells[cells.length].append(element('span', `type ${type}`, type));
		tr.lastElementChild.className = 'details';
		rows.append(tr);
	}
	if (events.length === 0) rows.append(emptyRow(showRoom ? 4 : 3, t(empty)));
}

function openMatchEvents(room) {
	matchEvents = { room, events: [], empty: 'matchEventsLoading', loading: false };
	showMatchEvents();
	const dialog = $('match-events-dialog');
	dialog.showModal();
	dialog.querySelector('.scroll').scrollTop = 0;
	loadMatchEvents();
}

async function loadMatchEvents() {
	const selected = matchEvents;
	const dialog = $('match-events-dialog');
	if (!dialog.open || !selected || selected.loading || selected.empty === 'matchEventsUnavailable') return;
	selected.loading = true;
	try {
		const matchId = encodeURIComponent(selected.room.matchId);
		const response = await api('GET', `/admin/api/events?matchId=${matchId}&limit=${EVENTS_READ}`);
		const { events } = await response.json();
		selected.events = events.reverse();
		selected.empty = 'noEvents';
	} catch (error) {
		if (matchEvents !== selected || !dialog.open) return;
		if (error instanceof Unauthorized) return askForToken(true);
		selected.events = [];
		selected.empty = error.status === 404 ? 'matchEventsUnavailable' : 'matchEventsFailed';
	} finally {
		selected.loading = false;
	}
	if (matchEvents === selected && dialog.open) showMatchEvents();
}

function showMatchEvents() {
	if (!matchEvents) return;
	const { room, events, empty } = matchEvents;
	$('match-events-title').textContent = t('matchEventsTitle', room.playtest ? t('playtestRoom', room.inviteCode) : room.inviteCode);
	showEventRows($('match-event-rows'), events, { empty });
}

function restoreMatchEventsFocus() {
	if ($('match-events-dialog').open || !matchEvents) return;
	const { room } = matchEvents;
	matchEvents = null;
	($(`view-match-events-${room.roomId}`) ?? document.querySelector('#tabs [data-view="rooms"]')).focus();
}

// The server keeps the latest results apart from the event log, newest first.
function showResults(latest) {
	const rows = $('result-rows');
	rows.replaceChildren();
	for (const e of latest) {
		const roomName = e.inviteCode ? (e.playtest ? t('playtestRoom', e.inviteCode) : e.inviteCode) : '–';
		const tr = row([formatTime(e.at), roomName, formatWinner(e.winnerSquadId),
			formatDuration(e.elapsedMs), e.reason, e.humans ?? '–', e.bots ?? '–', e.alive ?? '–', e.ghosts ?? '–']);
		for (const cell of [...tr.cells].slice(5)) cell.className = 'num';
		rows.append(tr);
	}
	if (latest.length === 0) rows.append(emptyRow(9, t('noResults')));
}

function downloadLog() {
	const mine = session;
	act(t('done.download'), async () => {
		const blob = await (await api('GET', '/admin/api/log')).blob();
		if (mine !== session) return; // The body may finish after sign-out or a token change.
		const link = document.createElement('a');
		link.href = URL.createObjectURL(blob);
		link.download = `keystone-events-${new Date().toISOString().replaceAll(':', '-').slice(0, 19)}.jsonl`;
		document.body.append(link);
		link.click();
		link.remove();
		setTimeout(() => URL.revokeObjectURL(link.href), 60000);
	});
}

// --- Tabs, dialog and messages -------------------------------------------------

function currentView() {
	if (location.hash === '#mix') return 'bots'; // Existing admin bookmarks.
	return VIEWS.includes(location.hash.slice(1)) ? location.hash.slice(1) : VIEWS[0];
}

function showView() {
	const view = currentView();
	for (const tab of document.querySelectorAll('#tabs [data-view]')) tab.setAttribute('aria-selected', String(tab.dataset.view === view));
	for (const panel of document.querySelectorAll('main [data-view]')) panel.hidden = panel.dataset.view !== view;
}

// Asks in a dialog on the page and resolves to true when the person confirms.
function ask(title, text, okLabel) {
	const dialog = $('confirm-dialog');
	$('confirm-title').textContent = title;
	$('confirm-text').textContent = text;
	$('confirm-ok').textContent = okLabel;
	return new Promise((resolve) => {
		const finish = (answer) => {
			$('confirm-ok').onclick = $('confirm-cancel').onclick = dialog.oncancel = null;
			dialog.close();
			resolve(answer);
		};
		$('confirm-ok').onclick = () => finish(true);
		$('confirm-cancel').onclick = () => finish(false);
		dialog.oncancel = (event) => { event.preventDefault(); finish(false); };
		dialog.showModal();
		$('confirm-cancel').focus();
	});
}

function toast(text, isError = false) {
	const item = element('div', `toast${isError ? ' error' : ''}`, text);
	item.setAttribute('role', isError ? 'alert' : 'status');
	$('toasts').append(item);
	setTimeout(() => item.remove(), isError ? 8000 : 3500);
}

function setStatus(key, values = [], kind = '') {
	status = { key, values, kind };
	$('status-text').textContent = t(key, ...values);
	$('status').className = `status ${kind}`.trim();
}

// --- Language -----------------------------------------------------------------

function locale() {
	return language === 'zh' ? 'zh-CN' : 'en';
}

function applyLanguage() {
	document.documentElement.lang = locale();
	document.title = t('title');
	for (const item of document.querySelectorAll('[data-i18n]')) item.textContent = t(item.dataset.i18n);
	for (const item of document.querySelectorAll('[data-i18n-placeholder]')) {
		item.placeholder = t(item.dataset.i18nPlaceholder);
		item.setAttribute('aria-label', item.placeholder);
	}
	for (const item of document.querySelectorAll('[data-i18n-label]')) item.setAttribute('aria-label', t(item.dataset.i18nLabel));
	$('language').textContent = t('switchTo');
	$('language').lang = language === 'zh' ? 'en' : 'zh-CN';
	setStatus(status.key, status.values, status.kind);
	showAuthentication();
	render();
	showMatchEvents();
}

// --- Small helpers ------------------------------------------------------------

function element(tag, className, text) {
	const item = document.createElement(tag);
	if (className) item.className = className;
	if (text !== undefined) item.textContent = text;
	return item;
}

function row(cells) {
	const tr = document.createElement('tr');
	for (const text of cells) tr.append(element('td', '', text));
	return tr;
}

function emptyRow(columns, text) {
	const tr = row([text]);
	tr.firstChild.colSpan = columns;
	tr.firstChild.className = 'empty';
	return tr;
}

function button(text, disabled, onClick, className) {
	const item = element('button', className, text);
	item.type = 'button';
	item.disabled = disabled;
	item.addEventListener('click', onClick);
	return item;
}

// Replacing the options of an open list closes it, so only replace them when they change.
function setOptions(select, options, value) {
	const key = JSON.stringify(options);
	if (select.dataset.options !== key) {
		select.dataset.options = key;
		select.replaceChildren(...options.map(([text, optionValue]) => new Option(text, optionValue)));
	}
	select.value = value;
}

function formatDuration(ms) {
	if (ms == null) return '–';
	const s = Math.max(0, Math.round(ms / 1000));
	const h = Math.floor(s / 3600);
	const rest = `${Math.floor(s / 60) % 60}:${String(s % 60).padStart(2, '0')}`;
	return h > 0 ? `${h}:${rest.padStart(5, '0')}` : rest;
}

function formatPreciseDuration(ms) {
	if (ms == null) return '–';
	const totalMs = Math.max(0, Math.round(ms));
	const wholeSeconds = Math.floor(totalMs / 1000);
	const remainderMs = totalMs % 1000;
	const base = formatDuration(wholeSeconds * 1000);
	if (remainderMs === 0) return base;
	const frac = String(remainderMs).padStart(3, '0').replace(/0+$/, '');
	return `${base}.${frac}`;
}

function formatCountdown(ms) {
	if (ms === null) return t('waiting');
	return ms === 0 ? t('starting') : t('startsIn', formatDuration(ms));
}

function formatWinner(squadId) {
	return squadId == null ? t('noWinner') : t('squad', squadId);
}

function formatTime(iso) {
	return iso ? new Date(iso).toLocaleTimeString(locale()) : '–';
}

function formatRate(bytesPerSecond) {
	if (bytesPerSecond >= 1e6) return `${(bytesPerSecond / 1e6).toFixed(2)} MB/s`;
	return `${(bytesPerSecond / 1e3).toFixed(1)} kB/s`;
}

function formatBytes(bytes) {
	return `${(bytes / 1024 / 1024).toFixed(bytes >= 100 * 1024 * 1024 ? 0 : 1)} MB`;
}

function formatSetting(name, value) {
	if (value === undefined) return '–';
	if (name === 'movement') return t('freeMovement', value);
	if (name === 'map') return `${value.name ?? 'arena'} (${value.width} × ${value.height})`;
	if (typeof value === 'boolean') return value ? t('on') : t('off');
	if (name === 'ghostBombCooldownMs') return `${value / 1000} ${t('seconds')}`;
	if (name === 'botMix') return value ? BOT_TIERS.map((tier) => `${t(`tier.${tier}`)} ${value[tier]}%`).join(' · ') : t('usualSplit');
	if (name === 'powerUpShare') return formatPowerUpPercent(value);
	if (name === 'enabledPowerUps') {
		const enabled = POWER_UP_SPECS.filter((spec) => value?.[spec.key] !== false);
		const disabled = POWER_UP_SPECS.filter((spec) => value?.[spec.key] === false);
		if (disabled.length === 0) return t('powerUpsAllOn', POWER_UP_SPECS.length);
		if (enabled.length === 0) return t('powerUpsAllOff', POWER_UP_SPECS.length);
		const sep = language === 'zh' ? '、' : ', ';
		if (disabled.length <= enabled.length) {
			return t('powerUpsSummaryOff', enabled.length, POWER_UP_SPECS.length, disabled.map((spec) => t(`powerUp.${spec.key}`)).join(sep));
		}
		return t('powerUpsSummaryOn', enabled.length, POWER_UP_SPECS.length, enabled.map((spec) => t(`powerUp.${spec.key}`)).join(sep));
	}
	if (name === 'collapseStartMs') return formatPreciseDuration(value);
	if (name.endsWith('Ms')) return formatDuration(value);
	return String(value);
}

// --- Sign-in ------------------------------------------------------------------

function hasAuthentication() {
	return authMethod === 'github' || Boolean(token);
}

function clearAuthentication() {
	token = null;
	authMethod = null;
	csrfToken = null;
	githubUser = null;
}

function showAuthentication() {
	const blocked = logoutPending || Boolean(logoutCredentials);
	$('login-panel').hidden = hasAuthentication();
	$('github-login').hidden = !authReady || !githubEnabled || blocked;
	$('token-panel').hidden = !authReady || githubEnabled || !tokenEnabled || blocked;
	$('auth-retry').hidden = authReady || blocked || authMessage === 'checkingSession';
	$('logout-retry').hidden = !logoutCredentials || logoutPending;
	$('login-message').textContent = authMessage ? t(authMessage) : '';
	$('login-message').hidden = !authMessage;
	$('login-message').className = ['authUnavailable', 'logoutFailed', 'sessionExpired', 'tokenRefused'].includes(authMessage)
		|| authMessage?.startsWith('login.') ? 'error' : 'muted';
	$('signed-in-user').textContent = githubUser ? t('signedInAs', githubUser.login) : '';
	$('signed-in-user').hidden = !githubUser;
	$('forget-token').hidden = !hasAuthentication();
}

// OAuth callback errors are a fixed, translated set. Remove the query parameter so
// a refresh never repeats an old error; never display arbitrary URL text.
function takeLoginError() {
	const params = new URLSearchParams(location.search);
	if (!params.has('login_error')) return null;
	const error = params.get('login_error');
	params.delete('login_error');
	const query = params.toString();
	history.replaceState(null, '', `${location.pathname}${query ? `?${query}` : ''}${location.hash}`);
	return `login.${['invalid_state', 'denied', 'not_allowed', 'failed'].includes(error) ? error : 'failed'}`;
}

function sessionIdentity(data) {
	return data.authenticated === true && data.method === 'github'
		&& typeof data.user?.id === 'string' && typeof data.user?.login === 'string' && data.user.login.length > 0
		&& typeof data.csrfToken === 'string' && data.csrfToken.length > 0;
}

async function readAuthSession() {
	const response = await fetch('/admin/auth/session', { cache: 'no-store', credentials: 'same-origin' });
	if (!response.ok) throw new Error('session unavailable');
	const data = await response.json();
	if (typeof data.githubEnabled !== 'boolean' || typeof data.tokenEnabled !== 'boolean') throw new Error('invalid session');
	return data;
}

async function bootstrapAuth(message = null) {
	if (logoutPending || logoutCredentials) return;
	clearSession();
	clearAuthentication();
	const mine = session;
	authReady = false;
	authMessage = 'checkingSession';
	showAuthentication();
	setStatus('checkingSession');
	try {
		const data = await readAuthSession();
		if (mine !== session) return;
		githubEnabled = data.githubEnabled;
		tokenEnabled = data.tokenEnabled;
		authReady = true;
		if (githubEnabled) localStorage.removeItem(TOKEN_KEY);
		if (githubEnabled && sessionIdentity(data)) {
			authMethod = 'github';
			csrfToken = data.csrfToken;
			githubUser = { id: data.user.id, login: data.user.login };
			authMessage = null;
			showAuthentication();
			setStatus('connecting');
			return poll();
		}
		const savedToken = !githubEnabled && tokenEnabled ? localStorage.getItem(TOKEN_KEY) : null;
		if (savedToken) return useToken(savedToken);
		authMessage = message ?? (!githubEnabled && !tokenEnabled ? 'adminDisabled' : null);
		showAuthentication();
		setStatus(message ?? 'notConnected', [], message ? 'error' : '');
	} catch {
		if (mine !== session) return;
		authMessage = 'authUnavailable';
		showAuthentication();
		setStatus('authUnavailable', [], 'error');
	}
}

function beginGitHubLogin(event) {
	if (!authReady || !githubEnabled || logoutPending || logoutCredentials) return event.preventDefault();
	clearSession();
	clearAuthentication();
	localStorage.removeItem(TOKEN_KEY);
	authMessage = 'signingIn';
	showAuthentication();
	setStatus('signingIn');
	// The link's same-origin href performs navigation and starts the OAuth flow.
}

function askForToken(refused = false) {
	clearSession();
	localStorage.removeItem(TOKEN_KEY);
	clearAuthentication();
	authMessage = refused ? (githubEnabled ? 'sessionExpired' : 'tokenRefused') : null;
	showAuthentication();
	setStatus(authMessage ?? 'notConnected', [], refused ? 'error' : '');
	if (!githubEnabled && tokenEnabled) $('token-input').focus();
}

// The dashboard stays hidden until the first authenticated poll succeeds.
function useToken(value) {
	if (!authReady || githubEnabled || !tokenEnabled || logoutPending || logoutCredentials) return;
	clearSession();
	clearAuthentication();
	token = value;
	authMethod = 'token';
	authMessage = null;
	showAuthentication();
	setStatus('connecting');
	return poll();
}

async function signOut() {
	if (logoutPending) return;
	if (!logoutCredentials && authMethod === 'github') {
		logoutCredentials = { csrfToken };
	}
	clearSession();
	clearAuthentication();
	localStorage.removeItem(TOKEN_KEY);
	const mine = session;
	if (!logoutCredentials) {
		authMessage = 'signedOut';
		showAuthentication();
		setStatus('signedOut');
		return;
	}
	logoutPending = true;
	authMessage = 'signingOut';
	showAuthentication();
	setStatus('signingOut');
	try {
		const revoke = () => fetch('/admin/auth/logout', {
			method: 'POST', cache: 'no-store', credentials: 'same-origin', headers: { 'X-CSRF-Token': logoutCredentials.csrfToken },
		});
		let response = await revoke();
		if (mine !== session) return;
		if (response.status === 403) {
			// A rotated CSRF value must never restore the dashboard during sign-out.
			const data = await readAuthSession();
			if (mine !== session) return;
			if (data.authenticated === false) response = { status: 401 };
			else if (sessionIdentity(data)) {
				logoutCredentials.csrfToken = data.csrfToken;
				response = await revoke();
				if (mine !== session) return;
			}
		}
		if (response.status !== 204 && response.status !== 401) throw new Error('logout unconfirmed');
		logoutCredentials = null;
		logoutPending = false;
		authMessage = 'signedOut';
		showAuthentication();
		setStatus('signedOut');
	} catch {
		if (mine !== session) return;
		logoutPending = false;
		authMessage = 'logoutFailed';
		showAuthentication();
		setStatus('logoutFailed', [], 'error');
	}
}

// Forgets everything the last session showed and drops its requests still on their way.
function clearSession() {
	session++;
	clearTimeout(pollTimer);
	if ($('confirm-dialog').open) $('confirm-cancel').click();
	matchEvents = null;
	$('match-events-dialog').close();
	for (const id of ['dashboard', 'tabs', 'forget-token']) $(id).hidden = true;
	$('signed-in-user').hidden = true;
	$('signed-in-user').textContent = '';
	$('token-input').value = '';
	$('toasts').replaceChildren();
	lastState = null;
	lastEvents = null;
	shownSettings = null;
	lastSettingValues = null;
	editedSettings.clear();
	for (const key of Object.keys(inFlightSettings)) delete inFlightSettings[key];
	for (const key of Object.keys(settingEditSeq)) delete settingEditSeq[key];
	settingsRoomId = null;
	renderWaveTable([]);
	$('collapse-preview').open = false;
	shownPowerUps = null;
	lastPowerUpValues = null;
	editedPowerUps.clear();
	for (const key of Object.keys(inFlightPowerUps)) delete inFlightPowerUps[key];
	for (const key of Object.keys(powerUpEditSeq)) delete powerUpEditSeq[key];
	powerUpSavesInFlight = 0;
	powerUpsRoomId = null;
	inviteCodes.clear();
	eventTypes.clear();
	botsRoomId = null;
	botsData = null;
	mixNowFilledFor = null;
	shownMix = undefined;
	shownSkills = null;
	skillSavesInFlight = 0;
	$('skills-note').textContent = '';
	for (const id of ['bot-rows', 'bulk-buttons', 'mix-now-rows', 'mix-next-rows', 'powerups-list', 'skills-list']) {
		$(id).replaceChildren();
		for (const key of ['key', 'language']) delete $(id).dataset[key];
	}
	for (const id of ['bots-room', 'bots-filter', 'bots-status', 'powerups-room']) {
		$(id).replaceChildren();
		delete $(id).dataset.options;
	}
	$('bots-summary').textContent = '';
	$('bots-search').value = '';
	for (const id of ['room-cards', 'result-rows', 'event-rows', 'match-event-rows', 'powerups-rows', 'settings-rows', 'settings-room', 'event-filter']) {
		$(id).replaceChildren();
		delete $(id).dataset.options;
	}
	for (const value of document.querySelectorAll('.stat .value')) value.textContent = '–';
	showMetricCharts();
	for (const id of ['total-phases', 'memory-heap', 'powerups-count', 'powerups-help']) $(id).textContent = '';
	for (const stat of document.querySelectorAll('.stat')) stat.classList.remove('ok', 'warn', 'bad');
	$('rooms-count').textContent = '0';
	$('powerups-form').reset();
	$('powerups-save').disabled = false;
	$('powerups-note').textContent = '';
	$('powerups-note').className = 'form-note muted';
	$('settings-form').reset();
	$('collapse-summary').textContent = '';
	$('collapse-summary').className = 'form-note muted';
}

// --- Start --------------------------------------------------------------------

$('token-form').addEventListener('submit', (event) => {
	event.preventDefault();
	if (!authReady || githubEnabled || !tokenEnabled || logoutPending || logoutCredentials) return;
	const value = $('token-input').value.trim();
	if (!value) return;
	localStorage.setItem(TOKEN_KEY, value);
	$('token-input').value = '';
	useToken(value);
});
$('forget-token').addEventListener('click', signOut);
$('logout-retry').addEventListener('click', signOut);
$('auth-retry').addEventListener('click', () => bootstrapAuth());
$('github-signin').addEventListener('click', beginGitHubLogin);
$('language').addEventListener('click', () => {
	language = language === 'zh' ? 'en' : 'zh';
	localStorage.setItem(LANGUAGE_KEY, language);
	applyLanguage();
});
for (const tab of document.querySelectorAll('#tabs [data-view]')) {
	tab.addEventListener('click', () => { location.hash = tab.dataset.view; });
}
window.addEventListener('hashchange', () => {
	showView();
	if (currentView() === 'bots' && hasAuthentication()) poll();
});
$('bots-room').addEventListener('change', (event) => { botsRoomId = event.target.value; botsData = null; render(); poll(); });
$('bots-filter').addEventListener('change', (event) => { botTierFilter = event.target.value; render(); });
$('bots-status').addEventListener('change', render);
$('mix-now').addEventListener('submit', applyMixNow);
$('mix-now').addEventListener('input', () => { $('mix-now-rows').dataset.draft = 'true'; });
$('mix-next').addEventListener('submit', saveMixNext);
$('mix-next').addEventListener('change', (event) => { if (event.target.name === 'mix-mode') updateMixNext(); });
$('mix-next-undo').addEventListener('click', () => fillMixNext(shownMix ?? null));
$('mix-current').addEventListener('click', () => {
	if (!botsData) return;
	const rows = $('mix-now-rows');
	delete rows.dataset.draft;
	writeMix(rows, tallyBots(botsData.bots));
	updateMixNow();
});
$('mix-even').addEventListener('click', () => {
	const total = botsData?.bots.length ?? 0;
	const base = Math.floor(total / BOT_TIERS.length);
	const mix = Object.fromEntries(BOT_TIERS.map((tier, index) => [tier, base + (index < total % BOT_TIERS.length ? 1 : 0)]));
	$('mix-now-rows').dataset.draft = 'true';
	writeMix($('mix-now-rows'), mix);
	updateMixNow();
});
$('bots-search').addEventListener('input', render);
$('powerups-form').addEventListener('submit', savePowerUps);
$('powerups-form').addEventListener('input', markPowerUpsChanged);
$('powerups-enable-all').addEventListener('click', () => setAllPowerUps(true));
$('powerups-disable-all').addEventListener('click', () => setAllPowerUps(false));
$('powerups-revert').addEventListener('click', () => {
	if (!shownPowerUps) return;
	if (powerUpSavesInFlight > 0) {
		for (const [kind, value] of Object.entries(shownPowerUps)) setPowerUpControl(kind, value);
		markPowerUpsChanged();
	} else {
		fillPowerUpsForm(shownPowerUps);
	}
});
$('skills-form').addEventListener('submit', saveSkills);
$('skills-form').addEventListener('input', renderSkillsState);
$('skills-revert').addEventListener('click', () => { if (shownSkills) { setSkillControls(shownSkills); renderSkillsState(); } });
$('skills-defaults').addEventListener('click', skillDefaults);
$('powerups-room').addEventListener('change', (event) => { powerUpsRoomId = event.target.value; render(); });
$('settings-form').addEventListener('submit', saveSettings);
$('settings-form').addEventListener('input', markChanged);
$('settings-revert').addEventListener('click', () => { if (shownSettings) fillSettingsForm(shownSettings); });
$('settings-room').addEventListener('change', (event) => { settingsRoomId = event.target.value; render(); });
$('event-filter').addEventListener('change', (event) => { eventFilter = event.target.value; render(); });
$('download-log').addEventListener('click', downloadLog);
$('match-events-close').addEventListener('click', () => $('match-events-dialog').close());
$('match-events-dialog').addEventListener('close', restoreMatchEventsFocus);

showView();
applyLanguage();
bootstrapAuth(takeLoginError());
