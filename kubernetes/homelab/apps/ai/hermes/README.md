# Hermes

Check Hermes status:

```sh
kubectl -n ai exec deploy/hermes -- hermes status
```

Run one prompt:

```sh
kubectl -n ai exec -it deploy/hermes -- hermes chat --query "say ok"
```

Start interactive chat in the pod:

```sh
kubectl -n ai exec -it deploy/hermes -- hermes chat
```

Start a fresh session with local Qwen through LiteLLM:

```sh
kubectl -n ai exec -it deploy/hermes -c app -- hermes chat --provider custom:litellm --model qwen3.5-4b
```

Use `/model` in an existing session to switch models. Qwen's 65,536-token window includes the system prompt, tool definitions, conversation and reply.

Start TUI in the pod:

```sh
kubectl -n ai exec -it deploy/hermes -- hermes chat --tui
```

Shell into pod:

```sh
kubectl -n ai exec -it deploy/hermes -- sh
```

Run Hermes inside pod:

```sh
hermes --help
hermes model
hermes
```

Open dashboard route:

```sh
open https://hermes.drmoo.io
```

Dashboard is exposed on `https://hermes.drmoo.io` through Envoy internal.
Gateway API remains exposed on service port `8642` as `agent`.
