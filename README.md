# Salesforce Employee Onboarding Portal

A Salesforce application that automates the employee onboarding process — from creating a new hire to generating their onboarding tasks, assigning each task to the right person, tracking progress, and reporting on time-to-onboard. Built on a custom data model with Apex trigger automation, Apex managed sharing, a Lightning Web Component, a Screen Flow, and reporting dashboards.

## What it does

When HR creates a new employee, the app generates a checklist of onboarding tasks from the department's template, assigns each task to its owner (HR, IT or the Manager), emails each owner a single summary of their tasks, gives those people access to that new hire only, tracks completion in real time, and marks the employee as onboarded once every task is done.

## Key features

- **Automated task generation** — When an employee is created, an Apex trigger generates tasks from the highest active version of the department's template. Each task is linked to the template task it came from, so nothing is ever created twice.
- **Department corrections** — If HR changes the department, the old department's tasks that nobody started are removed and the new department's are added. Started or completed tasks, and tasks HR added by hand, are kept.
- **Task owners** — Each task is assigned to a user: Manager tasks to the employee's Manager, HR/IT/Admin tasks to the template task's Default Assignee (or the template owner).
- **Grouped email notifications** — Each task owner gets one email listing all of their new tasks, and one daily reminder listing tasks due in 2 days.
- **Start-date changes** — Moving an employee's Joining Date shifts the due dates of all open tasks by the same number of days.
- **Manager changes** — Open Manager tasks move to the new Manager, and access moves with them.
- **Record-level security** — Employees and Documents are Private. HR sees everything through a group sharing rule; Managers and task owners see only the new hires they're involved with.
- **Live progress tracker (LWC)** — Progress bar and tasks grouped by type with owners. Updates immediately when tasks change, without reloading the page.
- **Template versioning** — Templates have *Version* and *Active* fields, so HR can roll out a new checklist without editing the old one.
- **HR intake flow** — A 3-step Screen Flow (details incl. Manager → confirm with the auto-selected template → done) creates the employee and triggers the automation.
- **Reports & dashboard** — Open/overdue tasks by type and average time-to-onboard by department, on a dashboard that runs as the viewer.

## Data model

| Object | Purpose | Relationship |
|--------|---------|--------------|
| `Employee__c` | The new hire record | Manager → User |
| `Onboarding_Task__c` | A task for an employee, with an owner (`Assigned_To__c`) and the template task it came from (`Template_Task__c`) | Master-Detail → Employee |
| `Onboarding_Template__c` | A reusable, versioned onboarding checklist per department | — |
| `Template_Task__c` | A task definition within a template, with a `Default_Assignee__c` | Master-Detail → Template |
| `Document__c` | Documents attached to an employee | Lookup → Employee |

## Apex automation

| Class / Trigger | Responsibility |
|-----------------|----------------|
| `EmployeeTrigger` + `EmployeeTriggerHandler` | Generate tasks on insert; on department change remove untouched old tasks and add the new ones; shift due dates on Joining Date change; reassign Manager tasks on Manager change |
| `OnboardingTaskGenerator` | Pick the highest active template, clone its tasks, assign owners, skip duplicates |
| `OnboardingDueDateService` | Shift open tasks' due dates when the start date moves |
| `OnboardingTaskTrigger` + `OnboardingTaskTriggerHandler` | Default task owners, *In Progress* status, sharing, emails, *Onboarded* roll-up |
| `StatusRollupService` | Flip employee to *Onboarded* and stamp the onboarded date when all tasks are complete |
| `EmployeeSharingService` | Apex managed sharing: Read access on an employee for their Manager and task owners |
| `OnboardingEmailService` | One email per task owner for new/reassigned tasks and reminders |
| `OnboardingReminderScheduler` | Daily job for tasks due in 2 days |
| `OnboardingProgressController` | Apex controller backing the progress tracker LWC |

All classes are documented with ApexDoc and covered by test classes (see [DEMO.md](DEMO.md#11-code-quality-and-tests)).

## Security model

| Object | Org-wide default | Extra access |
|--------|------------------|--------------|
| `Employee__c` | Private | *Onboarding HR* group (sharing rule, Read/Write); Manager and task owners (Apex sharing, Read) |
| `Onboarding_Task__c` | Controlled by Parent | Read on the employee is enough to edit its tasks |
| `Onboarding_Template__c` | Public Read Only | *Onboarding HR* group (sharing rule, Read/Write) |
| `Template_Task__c` | Controlled by Parent | — |
| `Document__c` | Private | *Onboarding HR* group (sharing rule, Read/Write) |

| Permission set | For |
|----------------|-----|
| `Onboarding_Portal_Access` | HR / onboarding admins (add them to the *Onboarding HR* group too) |
| `Onboarding_Manager_Access` | Managers and other task owners such as IT |

Neither grants View All Records.

## Why a custom task object?

`Onboarding_Task__c` is a custom object rather than the standard Task so it can be the detail side of a Master-Detail relationship to Employee (cascade delete, inherited sharing, roll-ups), hold custom lookups, avoid Activity archiving, and get its own report type. See [DEMO.md](DEMO.md) for the full comparison.

## Tech stack

- Salesforce Platform (Developer Edition), API version 67.0
- Apex (triggers, handlers, services, Apex managed sharing, schedulable jobs, unit tests)
- Lightning Web Components (Lightning Data Service, Refresh View API)
- Flow Builder (Screen Flow)
- Salesforce CLI (`sf`) for source-driven deployment

## Project structure

```
force-app/main/default/
├── classes/         Apex classes and tests
├── triggers/        Apex triggers
├── lwc/             Lightning Web Component (onboardingProgressTracker)
├── objects/         Custom objects, fields and the Apex sharing reason
├── flows/           HR intake Screen Flow (3 steps)
├── reports/         Onboarding reports
├── dashboards/      HR Onboarding Dashboard
├── groups/          Onboarding HR public group
├── sharingRules/    Sharing rules for the Onboarding HR group
└── permissionsets/  HR and Manager / task owner permission sets
scripts/apex/        One-time data backfill
manifest/package.xml
sfdx-project.json
```

## Deployment

Org-wide defaults must change before the sharing reason and sharing rules can be deployed, so deploy in this order:

```bash
# 1. Org-wide defaults
sf project deploy start \
  --source-dir force-app/main/default/objects/Employee__c/Employee__c.object-meta.xml \
  --source-dir force-app/main/default/objects/Document__c/Document__c.object-meta.xml \
  --source-dir force-app/main/default/objects/Onboarding_Template__c/Onboarding_Template__c.object-meta.xml

# 2. Fields, sharing reason and group
sf project deploy start --source-dir force-app/main/default/objects --source-dir force-app/main/default/groups

# 3. Sharing rules and permission sets
sf project deploy start --source-dir force-app/main/default/sharingRules --source-dir force-app/main/default/permissionsets

# 4. Everything else
sf project deploy start --source-dir force-app
```

Then:

1. Assign `Onboarding_Portal_Access` to HR users and add them to the **Onboarding HR** public group. Assign `Onboarding_Manager_Access` to Managers and IT task owners.
2. Create an onboarding template with template tasks for a department (set a **Default Assignee** on IT/HR tasks).
3. Schedule the reminder job from Anonymous Apex:
   ```apex
   System.schedule('Onboarding Task Reminders', '0 0 6 * * ?', new OnboardingReminderScheduler());
   ```
4. For an org with existing onboarding data, give old tasks an owner, build sharing, and link old tasks to their template tasks, once:
   ```bash
   sf apex run --file scripts/apex/backfill-onboarding.apex
   sf apex run --file scripts/apex/link-existing-tasks.apex
   ```

See [DEMO.md](DEMO.md) for a feature-by-feature walkthrough.

This project uses an Apex trigger-based approach for task generation (rather than record-triggered Flows) to keep the generation logic bulkified and fully unit-tested.
