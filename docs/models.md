# Models and measurements

[Documentation](README.md)

How "Quality" picks models is in [getting started](getting-started.md#models-and-quality). All speech models here write 14 languages.

## Speech

| | Model | Vietnamese | Mixed | English terms right | Size | Times real time |
|---|---|---|---|---|---|---|
| **Best**, and Automatic from 24 GB | Cohere Transcribe 2, Q8 | 3.8% | 13.6% | 45% | 2.4 GB | 26 |
| **Balanced**, and all but Fast below 24 GB | Cohere Transcribe 2, Q4 | 3.8% | 13.7% | 44% | 1.4 GB | 26 |
| **Fast**; the live transcript uses the same model on the Neural Engine | Cohere Transcribe 2 Nano, Q8 | 6.3% | 15.5% | 38% | 0.5 GB | 65 |

Word error rate on a MacBook with M4 and 16 GB: 240 FLEURS clips (Vietnamese) and 240 ViMedCSS clips (Vietnamese speech with English medical terms), punctuation and case ignored, Vietnamese given as the language. Clip by clip, best and balanced differ by no more than chance.

The live transcript and telling speakers apart run on the Neural Engine, which leaves the graphics chip to the writer and to other apps. Some chips have given nonsense for models that are right on others, so after the download each of the two hears a short clip with two voices once. If the answer is wrong, Quorum fetches the same model for the graphics chip instead and says so under Advanced. macOS translates a model for the chip at its first load, which took 6 to 17 seconds here; that happens after the download, not in a meeting.

On an iPhone, Fast on the Neural Engine writes the live transcript and whatever is done while the app is not in front. iPhones with 8 GB of memory or more can also download Balanced, which writes the words after a recording on the graphics chip while Quorum is in front ([iPhone](iphone.md)). The error rates above were measured on the Mac; on an iPhone neither they nor the speed of Balanced has been measured.

In the lists of models these numbers stand as "words wrong", for Vietnamese. For telling speakers apart they show the diarization error rate, the share of the time given to the wrong person or to nobody: 9.4% for Nemotron 3 Diarization on the Neural Engine and 9.2% for the one on the graphics chip, on the 16 English test meetings of AMI, as [their](https://huggingface.co/FluidInference/nemotron-3-diarization-coreml) [makers](https://huggingface.co/handy-computer/Nemotron-3-Diarization-gguf) give them. Quorum has not measured these itself.

Tried on 60 other clips of each set, and not offered: TinyASR (6.9% and 16.9%), Qwen3-ASR 1.7B (7.8% and 18.2%), Whisper large-v3-turbo (10.8% and 24.0%). TinyASR has a Vietnamese pack but none for Vietnamese and English together; its packs with English are for Spanish, Italian and Portuguese, Persian, Khmer, and Russian and Ukrainian.

## Writers

For 16 GB, on five made-up Vietnamese and English meetings of nine to ten minutes (`Tests/Writers`). What counts as kept is a search for spellings, so a fact left out on purpose counts as lost.

| | `qwen3.5:9b` (default) | `gemma4:12b` |
|---|---|---|
| Valid JSON, right kind of meeting | 5 of 5, 5 of 5 | 5 of 5, 5 of 5 |
| Numbers and dates kept | 26 of 39 | 25 of 39 |
| Technical terms kept | 31 of 32 | 27 of 32 |
| Tasks with the right owner | 12 of 13 | 10 of 13 |
| Memory while writing | 8.7 GB | 9.7 GB |
