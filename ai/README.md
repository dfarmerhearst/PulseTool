# Portable local AI files

For a portable copy, keep `runtime` and `models` inside this `ai` folder when copying Pulse. Pulse starts the runtime only when requested. These large files are ignored by Git and are not included in an ordinary GitHub clone; distribute them separately according to your organization's policies.

The starter package uses the Windows x64 CPU release of [llama.cpp b13721](https://github.com/ggml-org/llama.cpp/releases/tag/b13721) and these models:

- [Qwen2.5-1.5B-Instruct GGUF Q4_K_M](https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/tree/91cad51170dc346986eccefdc2dd33a9da36ead9), about 1.1 GB.
- [SmolLM2-1.7B-Instruct GGUF Q4_K_M](https://huggingface.co/HuggingFaceTB/SmolLM2-1.7B-Instruct-GGUF/tree/2d4a76a30b4af41ecd395c35725ac11688d4cfe4), about 1.1 GB.
- [Phi-3 Mini 4K Instruct GGUF q4](https://huggingface.co/microsoft/Phi-3-mini-4k-instruct-gguf/tree/a64113399c2f6b8ad3e11c394733a2ddadaa7f33), about 2.4 GB.

Their licenses are in `licenses`. The portable runtime loads one model at a time. Larger models can require more memory and CPU. Verify package and hardware compatibility before station deployment. Models can make mistakes; review their suggestions and use Pulse's existing confirmation dialogs for changes.

Downloaded release archive SHA-256: `70a96c31253011ed1950834ecb530e59a69054539a57d09ac87f83ca1ceea9a4`.

Starter model SHA-256: `6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e`.

SmolLM2 model SHA-256: `decd2598bc2c8ed08c19adc3c8fdd461ee19ed5708679d1c54ef54a5a30d4f33`.

Phi-3 model SHA-256: `8a83c7fb9049a9b2e92266fa7ad04933bb53aa1e85136b7b30f1b8000ff2edef`.
