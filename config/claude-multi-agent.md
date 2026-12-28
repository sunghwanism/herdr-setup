## Multi-agent (Herdr)

- `HERDR_ENV=1`인 세션에서 사용자가 멀티 에이전트를 요청하면, Agent 도구 대신 herdr skill을 사용해 현재 tab에 pane을 분할하고 에이전트를 띄운다. (이 규칙은 herdr 사용에 대한 사용자의 명시적 요청이다.)
- pane은 `--no-focus`로 만들고, 작업 디렉터리는 현재 프로젝트를 유지한다.
- `HERDR_ENV=1`이 아니면 Agent 도구를 사용한다.
