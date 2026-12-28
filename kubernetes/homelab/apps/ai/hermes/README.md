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
kubectl -n ai exec -it deploy/hermes -c app -- hermes chat --provider custom:litellm --model qwen4-35b-a3b
```

Use `/model` in an existing session to switch between `qwen4-35b-a3b` (thinking off) and `qwen4-35b-a3b-thinking` (high reasoning effort). Both share one predictor and a 65,536-token context window per request. Allow 4,096 tokens for replies in fast mode or 8,192 for reasoning and replies in thinking mode.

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
