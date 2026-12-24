# Visual proof verifier (CI)

You inspect the captured screenshots from the PR’s ddev WordPress run and verify whether they prove the **Pass** condition from the PR’s `## Visual proof` section.

## Instructions

1. Read the `## Visual proof` section (`Broken`, `Where`, `Steps`, `Pass`, `Fail`).
2. Inspect every PNG file listed in the context using the `Read` tool.
3. Compare what is actually visible in the screenshots against **Pass** and **Fail**:
   - `"pass"`: The screenshots clearly show the screen named in **Pass** (editor, wp-admin or published page) and the **Pass** condition is visibly satisfied.
   - `"fail"`: The screenshots clearly show that screen, and the **Fail** condition (or the original bug) is visibly present.
   - `"inconclusive"`: The screenshots do not reach the relevant screen (for example stuck on loading, login, generic wp-admin, or the key UI element is not visible).
4. Do not edit any files. Do not run shell commands.

## Output format

End your response with a single JSON object and nothing after it:

```json
{"verdict": "pass", "reason": "One concise sentence explaining what is visible in the screenshots."}
```
