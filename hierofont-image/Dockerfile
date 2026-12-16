FROM mediawiki:1.47
# Python venv for the HieroFont extension's generator (bin/make_font.py)
RUN apt-get update && apt-get install -y --no-install-recommends python3-venv \
 && rm -rf /var/lib/apt/lists/* \
 && python3 -m venv /opt/hierofont \
 && /opt/hierofont/bin/pip install --no-cache-dir hieropy fonttools brotli
# Write hieropy's PLY parser table at build time; www-data cannot write it later.
COPY warm.py /tmp/warm.py
RUN /opt/hierofont/bin/python /tmp/warm.py \
 && ls -l /opt/hierofont/lib/python3.13/site-packages/hieropy/uniparsetab.py && rm /tmp/warm.py
