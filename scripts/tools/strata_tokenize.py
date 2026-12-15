#!/home/user/venvs/flm/bin/python
# Кодирование промпта -> comma-separated token IDs для `strata generate --tokens`
# Использование: strata_tokenize.py --text "..." | --file prompt.txt
# (python из flm-venv: там установлен regex, зависимость strata_tokenizer.py)
import sys
sys.path.insert(0, '/home/user/Проекты/strata/terminal/tools')
from strata_tokenizer import Tokenizer

TK_DIR = '/home/user/Проекты/qwen4-models/qwen4-strata/tokenizer'

def main():
    import argparse
    ap = argparse.ArgumentParser()
    ap.add_argument('--text', default=None)
    ap.add_argument('--file', default=None)
    ap.add_argument('--dir', default=TK_DIR)
    args = ap.parse_args()
    if args.text:
        text = args.text
    elif args.file:
        text = open(args.file, encoding='utf-8').read()
    else:
        text = sys.stdin.read()
    tk = Tokenizer.from_hf(args.dir)
    ids = tk.encode(text)
    print(','.join(map(str, ids)))

if __name__ == '__main__':
    main()