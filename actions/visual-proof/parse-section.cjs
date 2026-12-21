'use strict';

const SECTION_HEADING = /^## Visual proof\s*$/m;
const SKIP_MARKER = /#skip_proof\b/;

function extractVisualProofSection(body) {
	if ('string' !== typeof body || !body.trim()) {
		return '';
	}

	const match = body.match(SECTION_HEADING);
	if (!match || undefined === match.index) {
		return '';
	}

	const start = match.index + match[0].length;
	const rest = body.slice(start);
	const next = rest.search(/^##\s|\n<!--start_gitstream/m);

	return (-1 === next ? rest : rest.slice(0, next)).trim();
}

function shouldCaptureVisualProof(body) {
	const section = extractVisualProofSection(body);

	if (!section) {
		return { capture: false, reason: 'missing-section', section: '' };
	}

	if (SKIP_MARKER.test(section)) {
		return { capture: false, reason: 'skip-proof', section };
	}

	return { capture: true, reason: 'ready', section };
}

function extractLabeledField(section, label) {
	if ('string' !== typeof section || !section.trim()) {
		return '';
	}

	const escaped = label.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
	const match = section.match(
		new RegExp(
			'\\*\\*' + escaped + ':\\*\\*\\s*([\\s\\S]*?)(?=\\n\\*\\*|$)',
			'i',
		),
	);
	return match ? match[1].trim() : '';
}

function extractBrokenCaption(section) {
	const match = (section || '').match(/\*\*Broken:\*\*\s*(.+)/i);
	if (match) {
		return match[1].trim();
	}
	return extractLabeledField(section, 'Broken');
}

function buildOverlayCaption(section) {
	const broken = extractBrokenCaption(section);
	const where = extractLabeledField(section, 'Where');
	const steps = extractLabeledField(section, 'Steps').replace(/\s+/g, ' ');
	const parts = [];

	if (broken) {
		parts.push('Broken: ' + broken);
	}
	if (where) {
		parts.push('Where: ' + where);
	}
	if (steps) {
		parts.push('Steps: ' + steps);
	}

	const text = parts.join(' · ');
	const max = 700;
	return text.length > max ? text.slice(0, max - 1) + '…' : text;
}

const FORBIDDEN_SHELL_CHARS = /[;&|`$<>\\\r\n'"()]/;

const FORBIDDEN_WP_GLOBAL_FLAGS =
	/(?:^|\s)--(?:exec|require|ssh|http|path|url|user|allow-root|context|skip-plugins|skip-themes|skip-packages)(?:=|\s|$)/i;

const ALLOWED_SETUP_PATTERNS = [
	/^wp elementor experiments activate [a-z0-9][a-z0-9_,-]*$/,
	/^wp plugin activate [a-z0-9][a-z0-9_-]*$/,
	/^wp option (?:update|add) elementor_[a-z0-9_:-]+ [a-zA-Z0-9_.,:/@-]+$/,
	/^wp post create(?:\s+--(?:post_type|post_status|post_title|post_name)=[a-zA-Z0-9_.-]+)+$/,
];

function validateSetupCommand(command) {
	if ('string' !== typeof command) {
		return false;
	}

	const trimmed = command.trim();
	if (
		!trimmed ||
		FORBIDDEN_SHELL_CHARS.test(trimmed) ||
		FORBIDDEN_WP_GLOBAL_FLAGS.test(trimmed)
	) {
		return false;
	}

	return ALLOWED_SETUP_PATTERNS.some((pattern) => pattern.test(trimmed));
}

function extractSetupCommands(section) {
	const raw = extractLabeledField(section, 'Setup');
	if (!raw) {
		return [];
	}

	return raw
		.split('\n')
		.map((line) =>
			line
				.trim()
				.replace(/^[-*]\s+/, '')
				.replace(/^`+|`+$/g, '')
				.trim(),
		)
		.filter((cmd) => validateSetupCommand(cmd));
}

module.exports = {
	extractVisualProofSection,
	shouldCaptureVisualProof,
	extractBrokenCaption,
	extractLabeledField,
	buildOverlayCaption,
	validateSetupCommand,
	extractSetupCommands,
};

if (require.main === module && '--test' === process.argv[2]) {
	const assert = require('assert');

	assert.equal(shouldCaptureVisualProof('').reason, 'missing-section');
	assert.equal(
		shouldCaptureVisualProof('## Summary\nHi').reason,
		'missing-section',
	);
	assert.equal(
		shouldCaptureVisualProof('## Visual proof\n#skip_proof\nDocs only.')
			.reason,
		'skip-proof',
	);
	assert.equal(
		shouldCaptureVisualProof(
			'## Visual proof\n**Where:** Editor\n**Steps:** click',
		).capture,
		true,
	);
	assert.equal(
		extractBrokenCaption(
			'**Broken:** Z-index stayed disabled.\n**Where:** Editor',
		),
		'Z-index stayed disabled.',
	);
	assert.ok(
		buildOverlayCaption(
			'**Broken:** Z-index stayed disabled.\n**Where:** Style → Position\n**Steps:** set Absolute then Z-index 5',
		).includes('Steps: set Absolute then Z-index 5'),
	);

	const withGitstream = [
		'## Visual proof',
		'**Steps:** open editor',
		'<!--start_gitstream_placeholder-->',
		'## 1. Problem',
	].join('\n');
	assert.ok(!extractVisualProofSection(withGitstream).includes('Problem'));

	assert.equal(
		validateSetupCommand('wp elementor experiments activate atomic_menu'),
		true,
	);
	assert.equal(
		validateSetupCommand('wp post create --post_type=page --post_title=Test'),
		true,
	);
	assert.equal(
		validateSetupCommand('wp elementor experiments activate foo; rm -rf /'),
		false,
	);
	assert.equal(
		validateSetupCommand('wp eval "system(\'id\');"'),
		false,
	);
	assert.equal(
		validateSetupCommand("wp option update x y --exec=system('id')"),
		false,
	);
	assert.equal(
		validateSetupCommand('wp option update x y --require=/tmp/p.php'),
		false,
	);
	assert.equal(
		validateSetupCommand('wp plugin activate foo --ssh=attacker@host'),
		false,
	);
	assert.equal(
		validateSetupCommand('wp post create /etc/passwd --post_type=page'),
		false,
	);
	assert.equal(
		validateSetupCommand('wp option update elementor_foo bar'),
		true,
	);
	assert.equal(
		validateSetupCommand('wp option update siteurl http://evil.test'),
		false,
	);
	assert.equal(validateSetupCommand('wp plugin activate --all'), false);
	assert.equal(
		validateSetupCommand('wp elementor experiments activate --all'),
		false,
	);

	const withSetup = [
		'**Broken:** Menu handle misaligned.',
		'**Setup:**',
		'- `wp elementor experiments activate atomic_menu`',
		'- `wp post create --post_type=page --post_status=publish --post_title=MenuTest`',
		'- `wp eval "evil()"`',
		'**Where:** Editor',
	].join('\n');
	assert.deepEqual(extractSetupCommands(withSetup), [
		'wp elementor experiments activate atomic_menu',
		'wp post create --post_type=page --post_status=publish --post_title=MenuTest',
	]);

	console.log('visual-proof parse tests passed');
}
