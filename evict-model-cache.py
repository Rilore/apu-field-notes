#!/usr/bin/env python3
# Вытеснение page cache моделей с диска (аналог vmtouch -e без root).
# Вызывается serve-champions.sh перед стартом: champion'ам нужно 13-24 GB резидент,
# а clean-кэш от предыдущих моделей держит до 15+ GB и не даёт аллокации завершиться (OOM 2026-12-06).
import os, sys

# Пути проекта через expanduser — переносимо и не содержит личных данных.
ROOTS = [os.path.expanduser(p) for p in
         ("~/Проекты/qwen4-models", "~/Проекты/radiance-models")]

def evict(path):
    n = 0
    try:
        fd = os.open(path, os.O_RDONLY)
        size = os.fstat(fd).st_size
        if size > 64 * 1024 * 1024:  # только большие файлы моделей
            os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_DONTNEED)
            n = 1
        os.close(fd)
    except OSError:
        pass
    return n

total = 0
for root in ROOTS:
    for dirpath, _, files in os.walk(root):
        for f in files:
            if f.endswith((".gguf", ".gguf.part", ".incomplete", ".strata", ".rad")):
                total += evict(os.path.join(dirpath, f))
print(f"evicted cache of {total} large model files")
