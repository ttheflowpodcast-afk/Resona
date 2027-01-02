"""Compare Resona's Swift translation path with pinned Marian greedy decoding."""
import argparse
import json
import os
import platform
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from host_parity import root, read, digest, prepare_role, compare_files


def reference():
    import torch
    from transformers import MarianMTModel, MarianTokenizer
    from exporters.seq import Decoder
    from sidecars import marian

    torch.set_num_threads(2)
    torch.manual_seed(42)
    marian()
    folder = Path('model')
    folder.mkdir()
    path = Path('.private/marian.json')
    inventory = read(root / 'models_manifest.json')
    pack = next(p for p in inventory['packs'] if p['role'] == 'mt')
    record = next(f for f in pack['files'] if f['name'] == path.name)
    if record['sha256'] != digest(path):
        raise ValueError('Frozen Marian tokenizer mismatch')
    shutil.copyfile(path, folder / path.name)
    pretrained = Path('.private/mt')
    tokenizer = MarianTokenizer.from_pretrained(pretrained, local_files_only=True)
    model = MarianMTModel.from_pretrained(
        pretrained, local_files_only=True, attn_implementation='eager').eval()
    decoder = Decoder(model).eval()
    rows = []
    with torch.inference_mode(), Path('python.srt').open('w', encoding='utf-8') as out:
        for block in Path('input.srt').read_text().strip().split('\n\n'):
            number, timing, text = block.split('\n', 2)
            batch = tokenizer('>>ara<< ' + text, padding='max_length',
                              max_length=64, return_tensors='pt')
            source = batch.input_ids[0][batch.attention_mask[0].bool()].tolist()
            hidden = model.model.encoder(**batch).last_hidden_state
            ids = torch.zeros(1, 64, dtype=torch.long)
            ids[0, 0] = model.config.decoder_start_token_id
            output = []
            for i in range(64):
                selector = torch.zeros(1, 1, 64)
                selector[0, 0, i] = 1
                logits = decoder(ids, hidden, selector, batch.attention_mask)
                token = int(logits[0, :model.config.pad_token_id].argmax())
                if token == model.config.eos_token_id:
                    break
                output.append(token)
                if i < 63:
                    ids[0, i+1] = token
            else:
                raise ValueError('Decoder did not finish')
            target = tokenizer.decode(output, skip_special_tokens=True)
            rows.append(dict(sourceIDs=source, targetIDs=output, text=target))
            out.write(f'{number}\n{timing}\n{target}\n\n')
    Path('reference.json').write_text(json.dumps(rows))
    return digest(path)


def build(native):
    source = root / 'ios_app/Sources'
    core = ('Captions', 'ExecutionPlan', 'Project', 'Speakers', 'Interchange', 'Tokenizer')
    args = ['swiftc', '-parse-as-library', '-swift-version', '6']
    args.extend(str(source / 'Core' / (name+'.swift')) for name in core)
    if native:
        native_dir = root / 'native'
        subprocess.run(['cargo', 'build', '--locked', '--release', '--target-dir', 'rust',
                        '--manifest-path', str(native_dir / 'resona_dsp/Cargo.toml')], check=True)
        args += ['-O', '-I', str(native_dir/'include'), '-L', 'rust/release', '-lresona_dsp']
        args.extend(str(source / 'CoreML' / (name+'.swift'))
                    for name in ('ModelFactory', 'Inference', 'ArtifactStore'))
    subprocess.run(args + [str(root / 'scripts/TranslationProbe.swift'), '-o', 'probe'], check=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--portable', action='store_true',
                        help='Use local pinned inputs on Linux to check tokenizer and serialization')
    args = parser.parse_args()
    native = not args.portable
    if native != (platform.system() == 'Darwin'):
        parser.error('Use --portable on Linux and the native invocation on macOS')
    frozen = read(root/'optimization_report.json')['hostSRT']
    role = read(root/'conversion_report.json')['mt']
    summary = {'host': platform.system()+' '+platform.machine(), 'macOS': platform.mac_ver()[0],
               'applicationBuild': read(root/'docs/evidence/apple-build.json')['revision'],
               'computePolicy': 'cpuAndNeuralEngine' if native else None,
               'checkpoint': role['source']['revision'], 'components': {}}
    with tempfile.TemporaryDirectory() as temp:
        os.chdir(temp)
        try:
            Path('.private').mkdir()
            shutil.copyfile(root / 'tests/translation.srt', 'input.srt')
            if digest('input.srt') != frozen['inputSHA256']:
                raise ValueError('Unknown SRT fixture')
            summary['inputSHA256'] = digest('input.srt')
            build(native)
            if native:
                shutil.copytree(root / 'conversion', 'conversion', ignore=shutil.ignore_patterns('__pycache__'))
                prepare_role('mt', True)
                candidate = read('conversion_report.json')['mt']
                for name, spec in role['components'].items():
                    actual = candidate['components'][name]
                    if any(actual[k] != spec[k] for k in ('inputs', 'outputs')):
                        raise ValueError('Marian feature contract mismatch')
                    matches = compare_files(spec['files'], actual['files'])
                    summary['components'][name] = matches
            else:
                Path('.private/mt').symlink_to(root / '.private/mt', target_is_directory=True)
                for name, f in role['source']['files'].items():
                    if digest(Path('.private/mt')/Path(name).name) != f['sha256']:
                        raise ValueError('Source checksum mismatch')
            summary['tokenizerSHA256'] = reference()
            summary['pythonOutputSHA256'] = digest('python.srt')
            subprocess.run(['./probe'] + ([] if native else ['--portable']), check=True, timeout=300)
            metrics = read('metrics.json')
            summary['metrics'] = metrics
            if native:
                summary['swiftOutputSHA256'] = digest('swift.srt')
        finally:
            os.chdir(root)
    passed = (metrics['native'] == native and metrics['cues'] == metrics['encoded'] ==
              metrics['decoded'] == 3 and metrics['restoredEdits'] and
              summary['pythonOutputSHA256'] == frozen['outputSHA256'])
    if native:
        passed = (passed and summary['swiftOutputSHA256'] == summary['pythonOutputSHA256']
                  and metrics['firstTokens'] == metrics['matchingTranslations'] ==
                  metrics['matchingTimes'] == metrics['coldComputations'] == 3
                  and metrics['warmComputations'] == 0 and metrics['matchingExports'])
    summary['passed'] = passed
    print('SRT_PROBE', json.dumps(summary), flush=True)
    Path('.build').mkdir(exist_ok=True)
    report = 'host-parity.json' if native else 'portable-srt.json'
    (Path('.build')/report).write_text(json.dumps(summary, indent=2)+'\n')
    if not passed:
        raise SystemExit('SRT comparison failed')


if __name__ == '__main__':
    main()
