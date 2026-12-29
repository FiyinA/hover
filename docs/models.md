# Models and endpoints

[Hover](../README.md) · [Benchmarks](development.md#benchmark) · [Speech options](speech.md)

Hover runs on Holo 4, H's model for operating a computer, through the [H Models API](https://platform.hcompany.ai/settings/api-keys).
There is nothing to choose. When a model is at its rate limit, refuses a request or is slow to start answering, Hover asks the next one:

| Order | Model | What it is |
| --- | --- | --- |
| 1 | `holo4-27b-hover` | Holo 4 27B, served for Hover |
| 2 | `holo4-27b` | The same model, on the endpoint open to every H Models user |
| 3 | `holo4-35b-a3b` | Another size of Holo 4. It reads the screen less well, so it never writes the answer to a question asked during a task |

## Your own server

Hover can run on any OpenAI-compatible server (vLLM, llama.cpp, LM Studio, MLX, Ollama…), on this Mac or on another machine.
The model must read images and call tools. For vLLM, start it with `--enable-auto-tool-choice --tool-call-parser qwen3_coder`.
[Models on this Mac](local-models.md) compares those that run on a laptop, with the command to start the best one.

In setup, or in **Hover → Settings… → Model & Voice**, choose **Your own server**, type its address and choose **Connect**. Hover asks the
server for its models and takes the first Holo it lists; you can pick another. If the server has no list, Hover asks you for the name of its
model, and tries it with a few words. A key, if the server asks for one, is kept in
the Vault. **Use H instead** in setup, or **Use** on the line of H’s servers, goes back to H.

Hover then uses that one model, with no per-minute limit and no race between models. It never calls H, even when your server
is down: it says so and stops.

### Its context

Give the server a context of **32,768 tokens or more** (`-c 32768` in llama.cpp, `--max-model-len` in vLLM, the context length in
LM Studio and Ollama). The instructions and tools of Hover take about 6,300 tokens, and a request late in a long task about 26,000
with them. If your server refuses a request, Hover asks again with fewer screenshots, then with a shorter history. If that is
refused too, Hover shows what the server says and keeps the whole conversation. Ollama does not refuse: it drops the oldest messages
without a word.

At two steps in three, a request extends the one before, so a server that keeps the prompt it has read only reads what is new. It
holds up to five screenshots, instead of three with H.

Hover also sends `reasoning_effort`: `medium` when the model should reason, `none` when it should not. A server that refuses one is asked
without it.

Some models, such as Mistral's, refuse two messages of the user in a row. Hover sends them in turns once the server has said so.

### What it does without

Some checks need the probabilities of a single token within two seconds. Hover asks them only of H's servers. On yours:

- in [hands-free mode](speech.md#hands-free-checks), every sentence heard is taken as said to Hover. Turn on the wake word if others talk
  near you;
- words said during a task are a new request or a correction, by simple rules. A question asked meanwhile is taken as a correction;
- a question before a risky action takes a plain yes or no, or a click. Holo does not read a longer answer.

### Where your data goes

| Address | What Hover sends |
| --- | --- |
| This Mac: `127.0.0.1`, `localhost` or `::1` | **Nothing leaves this Mac** |
| Any other machine | Your words, screen images and screen text go to that machine, and nothing to H. Over `http`, they are not encrypted |

macOS blocks `http` to a domain name: use `https`, or the IP address or `.local` name of the machine. Over `https`, this Mac must
trust the certificate of the server.

With a server on this Mac, Hover closes everything else it could send:

- no call to H: no model, sign-in or key check;
- no ElevenLabs or Gradium, even if they are connected: your voice is transcribed by [the model on this Mac](speech.md#on-this-mac);
- no address read by [a tool Holo made](configuration.md#preferences);
- no automatic update check. **Check for Updates…** asks you first, then contacts GitHub once.

Requests to the server ignore the proxy of the network settings, and Hover does not follow a redirection to another machine.

Three things stay outside of this:

- the websites and apps Hover uses for you are online as usual;
- the voice model is downloaded once from Hugging Face, when you choose **Download**;
- Hover cannot see what your server does. An address on this Mac that leads elsewhere (an SSH tunnel, a cloud model in
  Ollama) sends your data there.

### From Terminal

The same settings, before Hover opens:

```bash
defaults write io.holodive.agent baseURL http://127.0.0.1:8000/v1
defaults write io.holodive.agent model my-model
```

`HOLO_BASE_URL` and `HOLO_BASE_KEY` in `.env.holo` work too. The key goes to the address of the same file and to no other; without an address
there, it goes to `baseURL`. To go back to H, delete `baseURL` and `model` with `defaults delete`.

`endpoints` gives one model its own server while Hover stays on H. If that server cannot be reached or answers 404 or 5xx, its calls go to
the H Models API with `holo4-27b-hover` (`hFallbackModel`) for a minute, and the task log has a `fellBack` event.

See the [benchmark guide](development.md#benchmark) and the [model evaluation suite](../bench/models/README.md)
to compare models.
