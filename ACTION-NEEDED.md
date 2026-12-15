# Что нужно от пользователя — конкретный гайд (ничего не объясняйте, делаете всё сами)

Цель: получить >30 tok/s на Qwen3 / Qwen4-семействе на этом ноутбуке (Ryzen AI 7 350, Krackan, gfx1152 iGPU + XDNA2 NPU).

## Тезис
Сейчас `/etc/security/limits.conf` не содержит memlock → NPU-движок FastFlowLM и GTT-store в llama.cpp отказываются. Это единственное системное препятствие. Всё остальное уже готово.

## Что нужно сделать (одно действие):

### 1) Поднять memlock для всех пользователей (нужен sudo)
```bash
sudo nano /etc/security/limits.conf
```
В конец файла добавить (две строки):
```
*    soft    memlock    unlimited
*    hard    memlock    unlimited
```
(Если файла нет / хочется гарантировать — просто вставить обе строки; комментарии и старые строки не удалять.)

### 2) Перезагрузить ноутбук
```bash
sudo reboot
```
Проверка после загрузки:
```bash
ulimit -l      # ожидаем: unlimited
```
Если `unlimited` — OK. Если нет — проверьте что перезагрузка действительно состоялась.

## Чего делать НЕ нужно
- Ничего скачивать/устанавливать — FLM уже установлен в `/tmp/venv-flm`, модели Qwen4/Qwen3.8/Tiel — в `/home/user/Проекты/qwen4-models/`.
- Не нужно задавать HF-токен, менять переменные окружения, пересобирать движки.

## Что проверить после перезагрузки (я сделаю сам)
```bash
/tmp/venv-flm/bin/flm validate        # должен показать "Memlock Limit: infinity"
```

## Что можно запустить после перезагрузки (в порядке ожиданий)
| Модель / движок | Ожидание (официально для Ryzen AI 7 350) | Команда |
|---|---|---|
| Qwen3 0.6B — NPU (FLM) | **66.5 tok/s @1k**, 57.5 @2k, 44.5 @4k, 31.0 @8k | `/tmp/venv-flm/bin/flm run qwen3:0.6b` |
| Qwen3 1.7B — NPU (FLM) | **40.2 tok/s @1k**, 35.8 @2k, 30.8 @4k | `/tmp/venv-flm/bin/flm run qwen3:1.7b` |
| Qwen3.8-27B (NPU) | ~2-4 tok/s, не >30 | `/tmp/venv-flm/bin/flm run qwen3.8-mtp:27b` |
| Qwen4 UD-IQ2_XXS (Vulkan/ROCm) | ~5 tok/s | llama.cpp, уже проверено |
| Tiel-Coder UD-IQ3_XXS (Vulkan/ROCm) | ~6.7 tok/s | llama.cpp, уже проверено |

## Честно о 50 tok/s
- Qwen4-35B-A3B / Qwen3.8-27B **не даст** 50 tok/s на этом железе: лучший замер = 6.67 tok/s (Tiel IQ3_XXS Vulkan).
- >30 tok/s достигается только на малых Qwen3-0.6B/1.7B через NPU + memlock unlimited.
- Если нужно 50 tok/s — этого железо на данной конфигурации не даст.

## Где всё записано
- `/home/user/Проекты/qwen4-notes/wiki.md` — замеры и выводы
- `/home/user/Проекты/qwen4-notes/ACTION-NEEDED.md` — этот гайд
- `/home/user/Проекты/qwen4-notes/iq3_xxs-bench-rocm-boosts2.log` — отказ GTT store
