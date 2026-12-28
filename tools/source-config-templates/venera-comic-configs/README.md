# Venera comic source configuration

Independent repository starter. Venera's actual Comic Source UI consumes
a JSON array containing name, key, version and fileName, plus optional
absolute url. Relative JS files are resolved next to index.json. Never add
unreviewed or unauthorized plugins. The current index is intentionally empty;
only reviewed, active entries in catalog.json are generated into index.json.

1. Review the source's terms, copyright and plugin license, then record
   rightsUrl and lastReviewed (UTC date), and bump version.
2. Add an approved local JS file or approved HTTPS plugin URL. Read and verify
   the code before publication; CI does not execute or download plugins.
3. Run python3 validate.py to generate the compatible index; run
   python3 -m unittest discover -s tests and python3 validate.py --check.
4. Configure the index URL in Venera's Comic Source settings only after the
   repository is actually hosted and accessible. Private raw URLs may require
   authentication; never embed tokens in URLs. Host only approved metadata
   when using a public index.

Weekly CI validates syntax, uniqueness, local file existence, generated index
and review age (90 days). It does not automatically test third-party websites
or assume availability; manually check documented source URLs and terms,
disable stale/broken/unauthorized sources, increment version of changed plugins.
