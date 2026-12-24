Synthetic translation fixture for isolated-copy tests only. Do not copy `locale/` into the release.
Files under `locale/` become source packs in a disposable copy of the mod.
The Russian Blockly caption ADD_COMMENT in de.json is intentional: it checks that switching de to ru keeps a shared translated caption instead of falling back to English.
