import { pathToFileURL } from 'node:url';
import { run } from '@popomore/merge-tools/merge-pr';

// Keep this public policy aligned with the required Folio checks in Meta.
export const policy = {
  version: 1,
  repository: 'popomore/folio-reader',
  approvals: 0,
  checks: [
    { context: 'CI gate / gate', integration_id: 15368 },
    { context: 'pr-title', integration_id: 15368 },
  ],
};

if (process.argv[1] && pathToFileURL(process.argv[1]).href === import.meta.url) {
  try {
    process.exitCode = run(policy, process.argv.slice(2));
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
