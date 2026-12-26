# Teaching the model on the Mac what Kaido is

Holo 3.1 4B is made for using any computer. Kaido tells it 1,200 tokens of rules and tools with every request, and it still presses the wrong thing on
hard tasks. Here it learns the rules by heart, and how people ask for things.

| File | What it does |
|---|---|
| `make_examples.py` | invents apps and tasks, and writes down the right next step for each screen |
| `everyday.py` to `everyday4.py` | a hundred small apps with 764 ways to ask, in which nobody calls a button by its name |
| `messages.py` | "schreib ihr, dass ich mich verspäte" is "Ich verspäte mich.": sentences in parts, put together the way they are said and the way they are written. `GermanMessage.swift` in the app was tested against it |
| `words.py` | messages, questions to pass on, pages to read, and the days of the week |
| `moves.py` | the ways that need nothing on the screen: songs, searches, windows and desktops, menu commands, settings by name |
| `errands.py` | timers, reminders and the calendar, files by the hundred, long texts, and software that others build |
| `practise.py` | the model does invented tasks on its own, a referee looks at every step, and what it got wrong is the next lesson |
| `train.py`, `at_once.py` | learns from them with mlx-lm on a Mac with 16 GB. It saves itself and goes on where it was |
| `when_powered.sh` | runs something only while a charger is connected |
| `to_gguf.py` | turns what was learned into an add-on for llama.cpp, 24 MB beside a model of 2.5 GB |
| `grandmaster.sh`, `errands_round.sh` | teach `moves.py` and `errands.py` to a state that was trained before: learn, practise, learn from the mistakes, take the mean |
| `loop.sh`, `round.sh`, `after.sh` | several rounds of practising, learning and exams in one go, as they ran on the Mac where it was trained |
| `average.py`, `compare.sh` | the mean of several trained states, and the same tasks for each of them, to pick the best |
| `exam.py`, `window.py`, `tasks2.py` | whole tasks: fifteen in Kaido's practice window, twenty in apps that are in no lesson |
| `tasks3.py` | a third exam that was opened only once, when everything else was done |
| `tasks4.py`, `tasks5.py` | a fourth and a fifth: what isn't on the screen, and errands with files, documents, the calendar and software. They count the steps, too |
| `exam_original.py` | the same tasks for a model that hasn't learned anything |
| `facts.py`, `general.py` | questions that have nothing to do with the screen, to learn from and to check that nothing was forgotten |
| `whole.py`, `tasks_random.py`, `tasks_mixed.py` | the same tasks, random ones, mails, chats and other languages for the whole app on a Mac that only exists in memory |

```bash
python3 -m venv venv && venv/bin/pip install mlx-lm
EVERYDAY=0.68 python3 make_examples.py lessons 2800
LAYERS=16 SPACE=800 ./when_powered.sh venv/bin/python train.py HOLO_FOR_MLX lessons learned
# then in rounds: practise, learn from the mistakes together with new lessons, take the exams
python3 practise.py http://127.0.0.1:8080 mistakes.jsonl 15 1 4
PYTHONPATH=llama.cpp/gguf-py venv/bin/python to_gguf.py HOLO_FOR_MLX learned holo-kaido.lora.gguf
llama-server -m Holo-3.1-4B.gguf --lora holo-kaido.lora.gguf --port 8080 &
SERVER=http://127.0.0.1:8080 python3 exam.py && EXAM=2 SERVER=http://127.0.0.1:8080 python3 exam.py
```

Every screen, name and message in the lessons is invented. Nothing of a user is in them.
