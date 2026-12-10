# Layer the graphics libraries cairosvg needs onto the CI reproduction
# image. CI's ubuntu-26.04 runner has these; the slim base does not.
FROM tt-ci-repro:3.1.0rc1
RUN apt-get update && apt-get install -y --no-install-recommends \
      libcairo2 librsvg2-bin \
      libpango-1.0-0 libpangocairo-1.0-0 \
      libgdk-pixbuf-2.0-0 libffi-dev shared-mime-info \
      fonts-dejavu-core \
    && rm -rf /var/lib/apt/lists/*
