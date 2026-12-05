<!-- Describe the change. -->

<!--
If this adds or changes a migration (it runs automatically before the new code goes live, while the current code keeps serving):
- Is it safe to run while the current code serves? Adding tables, columns and concurrent indexes is; removing or renaming something the current code uses is not, so remove the code's use in an earlier deploy.
- If it can't be, say so here: it needs maintenance mode while it runs.
- Long backfills go in a rake task, run after the deploy, not in the migration.
-->
