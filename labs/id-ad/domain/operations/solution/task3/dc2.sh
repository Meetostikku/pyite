samba-tool fsmo show | grep -q '^PdcEmulationMasterRole owner: CN=NTDS Settings,CN=DC2,' ||
  samba-tool fsmo transfer --role=pdc -U administrator%Harbor-Admin-2026
