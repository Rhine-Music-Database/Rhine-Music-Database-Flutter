const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');

const baseline = '7b0dfd938abe7b33763276d289361f590fba2c7e';
const submodule = 'third_party/lyricon-api';
const root = path.resolve(__dirname, '..');
const patch = path.join(root, 'patches/lyricon-api/0001-remote-player.patch');

function git(cwd, ...args) {
    return execFileSync('git', ['--no-optional-locks', ...args], {
        cwd,
        encoding: 'utf8',
        stdio: 'pipe',
    }).trim();
}

// Gradle always runs this check: changing HEAD or the gitlink need not change any source bytes.
function prepareLyriconSources(buildDir, patchFile = patch) {
    const relative = path.relative(root, buildDir).split(path.sep).join('/');
    if (!relative.startsWith('build/')) {
        throw new Error('Lyricon output must be inside the repository build directory.');
    }
    const sdk = path.join(root, submodule);
    if (!fs.existsSync(path.join(sdk, '.git'))) {
        throw new Error(`Lyricon SDK missing. Run git submodule update --init --depth 1 ${submodule}`);
    }
    const entry = git(root, 'ls-files', '--stage', '--', submodule);
    const head = git(sdk, 'rev-parse', 'HEAD');
    if (entry !== `160000 ${baseline} 0\t${submodule}` || head !== baseline) {
        throw new Error(`Lyricon requires gitlink and SDK HEAD ${baseline}; got ${entry} and ${head}`);
    }
    const inputs = ['model/src/main', 'contract/src/main', 'provider/src/main'];
    if (git(sdk, 'status', '--porcelain', '--', ...inputs)) {
        throw new Error('Lyricon SDK sources have local changes; refusing to build.');
    }

    // Export canonical LF blobs, not a possibly CRLF checkout. Never patch or restore the submodule.
    const archive = execFileSync('git', ['archive', baseline, 'provider/src/main/kotlin'], { cwd: sdk });
    const output = path.join(buildDir, 'lyricon-provider');
    fs.mkdirSync(buildDir, { recursive: true });
    const staging = fs.mkdtempSync(path.join(buildDir, '.lyricon-provider-'));
    try {
        execFileSync('tar', ['-xf', '-'], { cwd: staging, input: archive });
        // A plain git apply inside a subdirectory can silently skip paths outside the Git prefix.
        const prefix = path.relative(root, staging).split(path.sep).join('/');
        git(root, 'apply', `--directory=${prefix}`, patchFile);
        fs.rmSync(output, { recursive: true, force: true });
        fs.renameSync(staging, output);
    } finally {
        fs.rmSync(staging, { recursive: true, force: true });
    }
}

module.exports = { prepareLyriconSources };

if (require.main === module) {
    prepareLyriconSources(process.argv[2]);
}
