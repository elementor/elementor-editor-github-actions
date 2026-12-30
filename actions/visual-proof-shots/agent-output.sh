#!/usr/bin/env bash
# Helpers for reading `cursor-agent --output-format=stream-json` logs. Source this file.

agent_result() {
	jq -rR 'fromjson? | select(type == "object" and .type == "result") | .result // empty' "$1"
}

agent_errors() {
	jq -rR '. as $line | if (try (fromjson | type) catch "") == "object" then empty else $line end' "$1"
}

report_agent_usage() {
	local role="$1" model="$2" log_file="$3" summary
	summary=$(
		jq -nrR --arg role "$role" --arg model "${model:-default}" '
			[inputs | fromjson? | select(type == "object")] as $events
			| [$events[] | select(.type == "tool_call" and .subtype == "started")] as $calls
			| (([$events[] | select(.type == "result")] | last) // {}) as $result
			| "role=\($role) model=\($model)"
				+ " tool_calls=\($calls | length)"
				+ " tool_turns=\([$calls[].model_call_id // empty] | unique | length)"
				+ " input=\($result.usage.inputTokens // "unknown")"
				+ " cache_read=\($result.usage.cacheReadTokens // "unknown")"
				+ " cache_write=\($result.usage.cacheWriteTokens // "unknown")"
				+ " output=\($result.usage.outputTokens // "unknown")"
		' "$log_file"
	) || return 0
	echo "[visual-proof:usage] ${summary}"
	if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
		printf -- '- Visual proof usage: `%s`\n' "$summary" >> "$GITHUB_STEP_SUMMARY"
	fi
}
