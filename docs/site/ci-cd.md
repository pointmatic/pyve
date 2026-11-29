# Pyve CI/CD Integration Examples

This guide provides comprehensive examples for integrating Pyve into CI/CD pipelines across different platforms.

!!! note "v3 commands"
    Use `pyve check` for CI-safe diagnostics (exit `0` pass / `2` warnings / `1` errors) — the removed `pyve doctor` / `pyve validate` commands hard-error. Dev/test environments are managed with the `pyve env` namespace (`pyve testenv …` still works as a deprecated alias). See [Migration](migration.md) and [Named Environments](environments.md).

## Table of Contents

- [Prerequisites](#prerequisites)
- [GitHub Actions](#github-actions)
- [GitLab CI](#gitlab-ci)
- [Docker](#docker)
- [Caching Strategies](#caching-strategies)
- [Best Practices](#best-practices)
- [Troubleshooting](#troubleshooting)

## Prerequisites

### The venv backend requires a Python version manager

**The venv backend requires a Python version manager — `asdf` or `pyenv`. Pyve does not fall back to a bare `python` on `PATH`.**

Pyve pins a Python version through a manager it can query; it never adopts whatever interpreter happens to be on `PATH`. With neither manager installed, `pyve init` stops before creating anything:

```
No Python version manager found.
Please install asdf (recommended) or pyenv
```

Two consequences worth stating plainly, because both look like they should work:

!!! warning "`actions/setup-python` is not sufficient on its own"
    It is the first thing a GitHub Actions author reaches for, and it produces a perfectly good `python` on `PATH` — which pyve still rejects, because an interpreter is not a manager. You can keep using it (it is the fastest way to *get* an interpreter onto a runner), but you must then register that interpreter with pyenv — see [Venv Workflow with pyenv](#venv-workflow-with-pyenv) below.

!!! note "asdf additionally needs its Python plugin"
    Pyve accepts `asdf` only when `asdf plugin list` contains `python`; without it, pyve warns and falls through to pyenv. Always pair `asdf` with `asdf plugin add python`. `pyenv` needs no plugin step — pyve detects it with a bare `command -v pyenv`, which makes it the lighter choice on a runner.

**The micromamba backend has no such requirement.** It brings its own Python, so no version manager is involved — which is why the micromamba examples below have no asdf or pyenv step at all.

### Pass `--python-version` explicitly in CI

`pyve init` does **not** adopt a version you installed a step earlier, and it does not read an existing `.tool-versions` / `.python-version` to decide what to pin. Without `--python-version` it pins **pyve's own default** — and then asks the version manager to install *that*, which on asdf or a stock pyenv means a from-source CPython build of a version you did not ask for.

```yaml
- run: asdf install python 3.11.7
- run: pyve init --python-version 3.11.7 --no-direnv   # not just `pyve init`
```

Interactively this is invisible: the wizard prompts you with the versions your manager already has. Non-interactive runs get no prompt, so the flag is the only way to say which version you meant. The same applies to a matrix axis — `${{ matrix.python-version }}` has no effect on the venv backend unless it reaches `pyve init`.

## GitHub Actions

### Basic Venv Workflow

The asdf steps below are **required**, not incidental — they are how pyve gets a version manager to pin against. Substituting `actions/setup-python` here does not work; see [Prerequisites](#the-venv-backend-requires-a-python-version-manager).

```yaml
name: Test with Venv
on: [push, pull_request]

jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      
      # Required: pyve's venv backend pins Python through a version manager.
      - name: Install asdf
        uses: asdf-vm/actions/setup@v3
      
      # `asdf plugin add python` is required — pyve rejects asdf without it.
      # Note this compiles CPython; see the pyenv workflow below to skip that.
      - name: Install Python
        run: |
          asdf plugin add python
          asdf install python 3.11.7
      
      - name: Install Pyve
        run: |
          git clone https://github.com/pointmatic/pyve.git /tmp/pyve
          /tmp/pyve/pyve.sh self install
      
      # --python-version is required to use the version installed above.
      # Without it pyve pins its own default and installs THAT instead.
      - name: Initialize environment
        run: pyve init --python-version 3.11.7 --no-direnv
      
      - name: Install dependencies
        run: pyve run pip install -r requirements.txt
      
      - name: Run tests
        run: pyve run pytest tests/ -v
      
      - name: Check environment
        run: pyve check
```

### Venv Workflow with pyenv

`pyenv` is usually the better choice on a runner: pyve detects it with a bare `command -v pyenv` (no plugin step), and — because pyenv treats **any directory under `$PYENV_ROOT/versions/` as an installed version** — you can register an interpreter you already have instead of building CPython from source.

That last point matters for job time. `asdf install python 3.11.7` compiles CPython, which costs minutes on every job. Symlinking an already-present interpreter into `$PYENV_ROOT/versions/` satisfies pyve's installed-version check immediately:

```yaml
name: Test with Venv (pyenv)
on: [push, pull_request]

jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4

      # Fetch a prebuilt interpreter — fast, but not sufficient by itself:
      # pyve needs a version manager, not an interpreter on PATH.
      - uses: actions/setup-python@v5
        with:
          python-version: '3.11.7'

      # Install into ~/.pyenv — the path pyve initializes automatically in a
      # non-interactive shell, so no extra wiring is needed. Set PYENV_ROOT
      # here rather than in `env:`, which does not expand `~`.
      - name: Install pyenv
        run: |
          echo "PYENV_ROOT=$HOME/.pyenv" >> "$GITHUB_ENV"
          git clone --depth 1 https://github.com/pyenv/pyenv.git "$HOME/.pyenv"
          echo "$HOME/.pyenv/bin" >> "$GITHUB_PATH"

      # Register the interpreter instead of compiling one. pyenv lists any
      # directory under versions/ — including a symlink — as installed.
      - name: Register Python with pyenv
        run: |
          mkdir -p "$PYENV_ROOT/versions"
          ln -s "$pythonLocation" "$PYENV_ROOT/versions/3.11.7"
          pyenv rehash            # generate shims for the registered version
          pyenv versions --bare   # → 3.11.7

      - name: Install Pyve
        run: |
          git clone https://github.com/pointmatic/pyve.git /tmp/pyve
          /tmp/pyve/pyve.sh self install

      # Must match the registered version, or pyve pins its own default
      # and pyenv builds that one from source — the cost we just avoided.
      - name: Initialize environment
        run: pyve init --python-version 3.11.7 --no-direnv

      - name: Install dependencies
        run: pyve run pip install -r requirements.txt

      - name: Run tests
        run: pyve run pytest tests/ -v

      - name: Check environment
        run: pyve check
```

`$pythonLocation` is set by `actions/setup-python` and points at the unpacked interpreter (e.g. `/opt/hostedtoolcache/Python/3.11.7/x64`). The symlinked directory must contain `bin/python`, since that is what pyve invokes to create the venv.

### Basic Micromamba Workflow

```yaml
name: Test with Micromamba
on: [push, pull_request]

jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      
      - name: Install Pyve
        run: |
          git clone https://github.com/pointmatic/pyve.git /tmp/pyve
          /tmp/pyve/pyve.sh self install
      
      - name: Initialize environment
        run: |
          pyve init --backend micromamba \
               --auto-bootstrap \
               --no-direnv \
               --strict
      
      - name: Run tests
        run: pyve run pytest tests/ -v
      
      - name: Check environment
        run: pyve check
```

### Advanced Workflow with Caching

```yaml
name: CI
on: [push, pull_request]

jobs:
  test:
    runs-on: ubuntu-latest
    strategy:
      matrix:
        python-version: ['3.10', '3.11', '3.12']
    
    steps:
      - uses: actions/checkout@v4
      
      - name: Cache Pyve installation
        uses: actions/cache@v3
        with:
          path: ~/.local/bin
          key: pyve-${{ runner.os }}-v1
      
      - name: Cache micromamba binary
        uses: actions/cache@v3
        with:
          path: ~/.pyve/bin/micromamba
          key: micromamba-${{ runner.os }}-v1
      
      - name: Cache environment
        uses: actions/cache@v3
        with:
          path: .pyve/envs
          key: env-${{ runner.os }}-py${{ matrix.python-version }}-${{ hashFiles('conda-lock.yml') }}
          restore-keys: |
            env-${{ runner.os }}-py${{ matrix.python-version }}-
      
      - name: Install Pyve
        run: |
          if [ ! -f ~/.local/bin/pyve ]; then
            git clone https://github.com/pointmatic/pyve.git /tmp/pyve
            /tmp/pyve/pyve.sh self install
          fi
      
      - name: Setup environment
        run: |
          pyve init --backend micromamba \
               --auto-bootstrap \
               --no-direnv \
               --strict
      
      - name: Verify setup
        run: pyve check
      
      - name: Run tests
        run: pyve run pytest tests/ --cov --cov-report=xml
      
      - name: Run linters
        run: |
          pyve run black --check .
          pyve run mypy src/
          pyve run ruff check
      
      - name: Upload coverage
        uses: codecov/codecov-action@v3
        with:
          file: ./coverage.xml
```

### Multi-Backend Testing

```yaml
name: Multi-Backend Tests
on: [push, pull_request]

jobs:
  test:
    runs-on: ${{ matrix.os }}
    strategy:
      matrix:
        os: [ubuntu-latest, macos-latest]
        backend: [venv, micromamba]
    
    steps:
      - uses: actions/checkout@v4
      
      - name: Install asdf (for venv)
        if: matrix.backend == 'venv'
        uses: asdf-vm/actions/setup@v3
      
      - name: Install Python (for venv)
        if: matrix.backend == 'venv'
        run: |
          asdf plugin add python
          asdf install python 3.11.7
      
      - name: Install Pyve
        run: |
          git clone https://github.com/pointmatic/pyve.git /tmp/pyve
          /tmp/pyve/pyve.sh self install
      
      - name: Initialize environment
        run: |
          if [ "${{ matrix.backend }}" = "micromamba" ]; then
            pyve init --backend micromamba --auto-bootstrap --no-direnv --strict
          else
            pyve init --backend venv --python-version 3.11.7 --no-direnv
          fi
      
      - name: Run tests
        run: pyve run pytest tests/
      
      - name: Check environment
        run: pyve check
```

### Release Workflow

```yaml
name: Release
on:
  push:
    tags:
      - 'v*'

jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      
      - name: Install Pyve
        run: |
          git clone https://github.com/pointmatic/pyve.git /tmp/pyve
          /tmp/pyve/pyve.sh self install
      
      - name: Setup environment
        run: pyve init --backend micromamba --auto-bootstrap --no-direnv --strict
      
      - name: Run tests
        run: pyve run pytest tests/
      
      - name: Build package
        run: pyve run python -m build
      
      - name: Publish to PyPI
        env:
          TWINE_USERNAME: __token__
          TWINE_PASSWORD: ${{ secrets.PYPI_TOKEN }}
        run: pyve run twine upload dist/*
```

## GitLab CI

### Basic Venv Pipeline

The `python:` base image supplies the interpreter; pyenv is still required, because pyve pins through a version manager. Registering the image's own interpreter avoids compiling a second one — see [Prerequisites](#the-venv-backend-requires-a-python-version-manager).

```yaml
image: python:3.11-slim

variables:
  PIP_CACHE_DIR: "$CI_PROJECT_DIR/.cache/pip"
  PYENV_ROOT: "/root/.pyenv"

cache:
  paths:
    - .cache/pip
    - .venv/

before_script:
  - apt-get update && apt-get install -y git curl
  # Required for the venv backend: a version manager pyve can query.
  - git clone --depth 1 https://github.com/pyenv/pyenv.git "$PYENV_ROOT"
  - export PATH="$PYENV_ROOT/bin:$PATH"
  # Register the image's interpreter rather than building one.
  - export PY_VERSION="$(python -c 'import platform; print(platform.python_version())')"
  - mkdir -p "$PYENV_ROOT/versions"
  - ln -sfn /usr/local "$PYENV_ROOT/versions/$PY_VERSION"
  - pyenv rehash
  - git clone https://github.com/pointmatic/pyve.git /tmp/pyve
  - /tmp/pyve/pyve.sh self install
  - export PATH="$HOME/.local/bin:$PATH"

stages:
  - test
  - lint
  - deploy

test:
  stage: test
  script:
    - pyve init --python-version "$PY_VERSION" --no-direnv
    - pyve run pytest tests/ -v --cov
  artifacts:
    reports:
      coverage_report:
        coverage_format: cobertura
        path: coverage.xml

lint:
  stage: lint
  script:
    - pyve init --python-version "$PY_VERSION" --no-direnv
    - pyve run black --check .
    - pyve run mypy src/
    - pyve run ruff check
```

### Basic Micromamba Pipeline

```yaml
image: ubuntu:latest

variables:
  PYVE_CACHE_DIR: "$CI_PROJECT_DIR/.cache/pyve"

cache:
  paths:
    - .cache/pyve
    - .pyve/envs/

before_script:
  - apt-get update && apt-get install -y git curl
  - git clone https://github.com/pointmatic/pyve.git /tmp/pyve
  - /tmp/pyve/pyve.sh self install
  - export PATH="$HOME/.local/bin:$PATH"

stages:
  - test
  - deploy

test:
  stage: test
  script:
    - pyve init --backend micromamba --auto-bootstrap --no-direnv --strict
    - pyve check
    - pyve run pytest tests/ -v
```

### Advanced Pipeline with Multiple Jobs

```yaml
image: ubuntu:latest

variables:
  PYVE_CACHE_DIR: "$CI_PROJECT_DIR/.cache/pyve"

cache:
  key: ${CI_COMMIT_REF_SLUG}
  paths:
    - .cache/pyve
    - .pyve/envs/
    - ~/.pyve/bin/

stages:
  - setup
  - test
  - lint
  - build
  - deploy

setup:
  stage: setup
  script:
    - apt-get update && apt-get install -y git curl
    - git clone https://github.com/pointmatic/pyve.git /tmp/pyve
    - /tmp/pyve/pyve.sh self install
    - export PATH="$HOME/.local/bin:$PATH"
    - pyve init --backend micromamba --auto-bootstrap --no-direnv --strict
    - pyve check
  artifacts:
    paths:
      - .pyve/envs/
    expire_in: 1 hour

test:unit:
  stage: test
  dependencies:
    - setup
  script:
    - export PATH="$HOME/.local/bin:$PATH"
    - pyve run pytest tests/unit/ -v

test:integration:
  stage: test
  dependencies:
    - setup
  script:
    - export PATH="$HOME/.local/bin:$PATH"
    - pyve run pytest tests/integration/ -v

lint:black:
  stage: lint
  dependencies:
    - setup
  script:
    - export PATH="$HOME/.local/bin:$PATH"
    - pyve run black --check .

lint:mypy:
  stage: lint
  dependencies:
    - setup
  script:
    - export PATH="$HOME/.local/bin:$PATH"
    - pyve run mypy src/

build:
  stage: build
  dependencies:
    - setup
  script:
    - export PATH="$HOME/.local/bin:$PATH"
    - pyve run python -m build
  artifacts:
    paths:
      - dist/
    expire_in: 1 week

deploy:
  stage: deploy
  dependencies:
    - build
  script:
    - export PATH="$HOME/.local/bin:$PATH"
    - pyve run twine upload dist/*
  only:
    - tags
```

## Docker

### Venv Dockerfile

```dockerfile
FROM python:3.11-slim

WORKDIR /app

# Install system dependencies
RUN apt-get update && \
    apt-get install -y git curl && \
    rm -rf /var/lib/apt/lists/*

# Install pyenv — required for the venv backend. The image already has an
# interpreter, but pyve pins through a version manager, never through PATH.
ENV PYENV_ROOT="/root/.pyenv"
RUN git clone --depth 1 https://github.com/pyenv/pyenv.git "$PYENV_ROOT"
ENV PATH="$PYENV_ROOT/bin:$PATH"

# Register the image's own interpreter instead of compiling a second one.
RUN PY_VERSION="$(python -c 'import platform; print(platform.python_version())')" && \
    mkdir -p "$PYENV_ROOT/versions" && \
    ln -sfn /usr/local "$PYENV_ROOT/versions/$PY_VERSION" && \
    pyenv rehash && \
    echo "$PY_VERSION" > /tmp/py-version

# Install Pyve
RUN git clone https://github.com/pointmatic/pyve.git /tmp/pyve && \
    /tmp/pyve/pyve.sh self install && \
    rm -rf /tmp/pyve

# Add Pyve to PATH
ENV PATH="/root/.local/bin:$PATH"

# Copy project files
COPY requirements.txt .
COPY . .

# Initialize environment and install dependencies
RUN pyve init --python-version "$(cat /tmp/py-version)" --no-direnv && \
    pyve run pip install -r requirements.txt

# Run application
CMD ["pyve", "run", "python", "app.py"]
```

### Micromamba Dockerfile

```dockerfile
FROM ubuntu:22.04

WORKDIR /app

# Install system dependencies
RUN apt-get update && \
    apt-get install -y git curl && \
    rm -rf /var/lib/apt/lists/*

# Install Pyve
RUN git clone https://github.com/pointmatic/pyve.git /tmp/pyve && \
    /tmp/pyve/pyve.sh self install && \
    rm -rf /tmp/pyve

# Add Pyve to PATH
ENV PATH="/root/.local/bin:$PATH"

# Copy environment files
COPY environment.yml conda-lock.yml ./

# Initialize environment
RUN pyve init --backend micromamba --auto-bootstrap --no-direnv --strict

# Copy application code
COPY . .

# Verify setup
RUN pyve check

# Run application
CMD ["pyve", "run", "python", "app.py"]
```

### Multi-Stage Dockerfile (Optimized)

```dockerfile
# Stage 1: Build environment
FROM ubuntu:22.04 AS builder

WORKDIR /app

RUN apt-get update && \
    apt-get install -y git curl && \
    rm -rf /var/lib/apt/lists/*

RUN git clone https://github.com/pointmatic/pyve.git /tmp/pyve && \
    /tmp/pyve/pyve.sh self install

ENV PATH="/root/.local/bin:$PATH"

COPY environment.yml conda-lock.yml ./

RUN pyve init --backend micromamba --auto-bootstrap --no-direnv --strict

# Stage 2: Runtime
FROM ubuntu:22.04

WORKDIR /app

# Copy Pyve and environment from builder
COPY --from=builder /root/.local/bin /root/.local/bin
COPY --from=builder /root/.pyve /root/.pyve
COPY --from=builder /app/.pyve /app/.pyve

ENV PATH="/root/.local/bin:$PATH"

# Copy application code
COPY . .

# Run application
CMD ["pyve", "run", "python", "app.py"]
```

### Docker Compose Example

```yaml
version: '3.8'

services:
  app:
    build:
      context: .
      dockerfile: Dockerfile
    volumes:
      - .:/app
      - pyve-cache:/root/.pyve
    environment:
      - PYTHONUNBUFFERED=1
    command: pyve run python app.py
  
  test:
    build:
      context: .
      dockerfile: Dockerfile
    volumes:
      - .:/app
      - pyve-cache:/root/.pyve
    command: pyve run pytest tests/

volumes:
  pyve-cache:
```

## Caching Strategies

### GitHub Actions Caching

**Cache Micromamba Binary:**
```yaml
- name: Cache micromamba
  uses: actions/cache@v3
  with:
    path: ~/.pyve/bin/micromamba
    key: micromamba-${{ runner.os }}-v1
```

**Cache Environment:**
```yaml
- name: Cache environment
  uses: actions/cache@v3
  with:
    path: .pyve/envs
    key: env-${{ runner.os }}-${{ hashFiles('conda-lock.yml') }}
    restore-keys: |
      env-${{ runner.os }}-
```

**Cache Venv:**
```yaml
- name: Cache venv
  uses: actions/cache@v3
  with:
    path: .venv
    key: venv-${{ runner.os }}-${{ hashFiles('requirements.txt') }}
    restore-keys: |
      venv-${{ runner.os }}-
```

### GitLab CI Caching

```yaml
cache:
  key: ${CI_COMMIT_REF_SLUG}
  paths:
    - .pyve/envs/
    - ~/.pyve/bin/
    - .venv/
  policy: pull-push
```

### Docker Layer Caching

```dockerfile
# Cache Pyve installation
RUN --mount=type=cache,target=/root/.cache/pip \
    git clone https://github.com/pointmatic/pyve.git /tmp/pyve && \
    /tmp/pyve/pyve.sh self install

# Cache environment creation
RUN --mount=type=cache,target=/root/.pyve \
    pyve init --backend micromamba --auto-bootstrap --no-direnv --strict
```

## Best Practices

### 1. Install a Python Version Manager Before Pyve (venv backend)

The venv backend requires `asdf` or `pyenv`; pyve does not fall back to a bare `python` on `PATH`. This step fails the job before any pyve command runs, so put it first — see [Prerequisites](#the-venv-backend-requires-a-python-version-manager).

```yaml
# asdf — note the plugin step; pyve rejects asdf without it
- uses: asdf-vm/actions/setup@v3
- run: asdf plugin add python

# or pyenv — no plugin step needed, and can register a prebuilt interpreter
- run: git clone --depth 1 https://github.com/pyenv/pyenv.git "$PYENV_ROOT"
```

The micromamba backend brings its own Python and needs neither.

### 2. Always Use `--no-direnv` in CI

Direnv is not needed in CI environments:

```bash
pyve init --no-direnv
```

### 3. Use `--auto-bootstrap` for Micromamba

Skip interactive prompts in CI:

```bash
pyve init --backend micromamba --auto-bootstrap
```

### 4. Use `--strict` for Lock File Validation

Ensure reproducibility:

```bash
pyve init --backend micromamba --strict
```

### 5. Cache Aggressively

Cache everything that doesn't change often:
- Micromamba binary
- Python environments
- Package caches

### 6. Run `pyve check` for Verification

Verify environment setup:

```bash
pyve check
```

### 7. Use `pyve run` for All Commands

Consistent execution:

```bash
pyve run pytest tests/
pyve run black .
pyve run mypy src/
```

### 8. Pin Lock Files

Always use lock files for reproducibility:
- `conda-lock.yml` for micromamba
- `requirements.txt` (with hashes) for venv

### 9. Test Both Backends

If your project supports both:

```yaml
strategy:
  matrix:
    backend: [venv, micromamba]
```

### 10. Use Matrix Builds

Test multiple Python versions:

```yaml
strategy:
  matrix:
    python-version: ['3.10', '3.11', '3.12']
```

### 11. Fail Fast

Use `--strict` to catch issues early:

```bash
pyve init --strict
```

### 12. Gate on Lock File Currency

Add a pre-build step that fails CI if `conda-lock.yml` is out of date with `environment.yml`. This catches `environment.yml` edits that weren't followed by `pyve lock`:

```yaml
- name: Verify lock file is up to date
  run: pyve lock --check
```

`pyve lock --check` uses mtime comparison only — it does not invoke `conda-lock` and does not require it to be installed. Exit 0 means current; exit 1 means stale or missing.

## Troubleshooting

### No Python Version Manager Found

**Problem:** `pyve init` fails with `No Python version manager found. Please install asdf (recommended) or pyenv` — often on a runner where `python --version` works fine.

**Cause:** the venv backend needs a manager pyve can query, not an interpreter on `PATH`. `actions/setup-python` (or a distro `python3`) satisfies the shell but not pyve.

**Solution:** install `asdf` or `pyenv` before `pyve init`. If you already fetched an interpreter, register it with pyenv rather than building a second one — see [Venv Workflow with pyenv](#venv-workflow-with-pyenv):

```bash
mkdir -p "$PYENV_ROOT/versions"
ln -s "$pythonLocation" "$PYENV_ROOT/versions/3.11.7"
```

### asdf Found But Python Plugin Not Installed

**Problem:** `asdf found but Python plugin not installed`, or `Failed to pin Python <version> via asdf`.

**Solution:** pyve accepts asdf only when the python plugin is present. Add it in the same step that installs asdf:

```bash
asdf plugin add python
```

### Micromamba Not Found

**Problem:** Micromamba binary not found in CI.

**Solution:** Ensure `--auto-bootstrap` is used:

```bash
pyve init --backend micromamba --auto-bootstrap
```

### Cache Not Working

**Problem:** Environment not restored from cache.

**Solution:** Check cache key includes lock file hash:

```yaml
key: env-${{ runner.os }}-${{ hashFiles('conda-lock.yml') }}
```

### Lock File Stale

**Problem:** Lock file is older than environment.yml.

**Solution:** Regenerate lock file:

```bash
pyve lock   # detects platform automatically
# commit the updated conda-lock.yml before the next CI run
```

### Permission Denied

**Problem:** Permission errors when installing Pyve.

**Solution:** Ensure proper permissions:

```bash
chmod +x /tmp/pyve/pyve.sh
/tmp/pyve/pyve.sh self install
```

### Environment Not Found

**Problem:** `pyve run` fails with "No environment found".

**Solution:** Ensure `pyve init` ran successfully:

```bash
pyve init --no-direnv
pyve check  # Verify setup
pyve run python --version
```

### Slow Builds

**Problem:** CI builds are slow.

**Solution:** Implement caching:

```yaml
- name: Cache environment
  uses: actions/cache@v3
  with:
    path: .pyve/envs
    key: env-${{ hashFiles('conda-lock.yml') }}
```

### Command Not Found in Environment

**Problem:** Command not found when using `pyve run`.

**Solution:** Ensure package is in dependencies:

```yaml
# environment.yml
dependencies:
  - pytest
  - black
  - mypy
```

### Docker Build Fails

**Problem:** Docker build fails during environment creation.

**Solution:** Use `--no-direnv` and check logs:

```dockerfile
RUN pyve init --backend micromamba --auto-bootstrap --no-direnv --strict && \
    pyve check
```

### GitLab CI PATH Issues

**Problem:** `pyve` command not found in GitLab CI.

**Solution:** Export PATH in before_script:

```yaml
before_script:
  - export PATH="$HOME/.local/bin:$PATH"
```

### Matrix Build Failures

**Problem:** Some matrix combinations fail.

**Solution:** Use conditional steps:

```yaml
- name: Setup for venv
  if: matrix.backend == 'venv'
  run: asdf install python ${{ matrix.python-version }}

# Pass the matrix version through to pyve — otherwise it pins its own
# default and the matrix axis has no effect on the venv backend.
- name: Initialize (venv)
  if: matrix.backend == 'venv'
  run: pyve init --python-version ${{ matrix.python-version }} --no-direnv
```

## Additional Resources

- [Testing](testing.md) - Two-environment model and the `pyve test` / `pyve env` flow used in CI
- [Pyve Repository](https://github.com/pointmatic/pyve)
- [GitHub Actions Documentation](https://docs.github.com/en/actions)
- [GitLab CI Documentation](https://docs.gitlab.com/ee/ci/)
- [Docker Documentation](https://docs.docker.com/)
- [conda-lock Documentation](https://conda.github.io/conda-lock/)

## Contributing

Found an issue or have a suggestion? Please open an issue or submit a pull request on GitHub.
