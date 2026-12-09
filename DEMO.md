# Demo Guide — Employee Onboarding Portal

How to see each feature working in the org, and what to expect.

---

## Data model

```mermaid
erDiagram
    Employee__c ||--o{ Onboarding_Task__c : "Master-Detail"
    Employee__c ||--o{ Document__c : "Lookup"
    Onboarding_Template__c ||--o{ Template_Task__c : "Master-Detail"
    Onboarding_Template__c ||..o{ Employee__c : "matched by Department"
    User ||--o{ Onboarding_Task__c : "Assigned To"
    User ||--o{ Template_Task__c : "Default Assignee"
    User ||--o{ Employee__c : "Manager"

    Employee__c {
        Text Name
        Email Email__c
        Picklist Department__c
        Date Joining_Date__c
        Picklist Status__c
        Lookup Manager__c
        Date Onboarded_Date__c
    }
    Onboarding_Task__c {
        Text Name
        Picklist Task_Type__c
        Picklist Status__c
        Date Due_Date__c
        Lookup Assigned_To__c
        Lookup Template_Task__c
    }
    Onboarding_Template__c {
        Text Name
        Picklist Department__c
        Number Version__c
        Checkbox Active__c
    }
    Template_Task__c {
        Text Name
        Picklist Task_Type__c
        Number Days_to_Complete__c
        Lookup Default_Assignee__c
    }
    Document__c {
        Text Name
    }
```

| Relationship | Type | Reason |
|---|---|---|
| Onboarding Task → Employee | Master-Detail | A task has no meaning without its employee; it inherits the employee's sharing and is deleted with it. |
| Template Task → Onboarding Template | Master-Detail | A template task only exists as part of a template. |
| Document → Employee | Lookup | Documents may need to be retained for compliance even if the employee record is removed. |
| Onboarding Template ↔ Employee | Matched by Department | Templates are resolved at runtime, so HR can change templates without touching employee records. |
| Onboarding Task → User (Assigned To) | Lookup | The person responsible for the task: receives its emails and gets access to the employee. |

### Why a custom object for onboarding tasks instead of the standard Task?

| Need | Standard Task (Activity) | Custom `Onboarding_Task__c` |
|---|---|---|
| Master-Detail to Employee (cascade delete, inherited sharing, roll-up summaries) | Not possible: Task links to records through the polymorphic `WhatId`/`WhoId` fields | Yes |
| Custom lookup fields (e.g. to templates or documents) | Not supported on Activity | Yes |
| Long-term history for onboarding reports | Tasks are archived after ~365 days and drop out of standard queries and reports | Kept indefinitely |
| Reporting | Limited Activity report types | Own report type (used by *Open Overdue Tasks by Type*) |
| Separation from sales work | Mixed into users' *My Tasks*, calendar and activity timelines | Isolated onboarding checklist |

**Trade-off:** the custom object gives up Task's built-in reminders, *My Tasks* list and mobile notifications. These are replaced by `OnboardingEmailService` (emails to each task's owner) and `OnboardingReminderScheduler` (reminders 2 days before the due date).

---

## Who owns each task

Every Onboarding Task has an **Assigned To** user, set when the task is generated:

| Task type | Assigned to |
|---|---|
| Manager | The employee's **Manager** |
| HR / IT / Admin | The template task's **Default Assignee** (e.g. the IT admin for *Provision Laptop*) |
| Any type, no Default Assignee | The **template owner** (the HR user who maintains the template) |

Tasks HR adds by hand without an owner default to the Manager (Manager tasks) or to the person creating them. HR can reassign any task by changing **Assigned To**; the new owner is emailed and gets access to the employee.

---

## Sharing and security

| Object | Org-wide default | Who else gets access |
|---|---|---|
| Employee | **Private** | *Onboarding HR* group: Read/Write on all (sharing rule). The employee's Manager and every task owner: Read on **that employee only** (Apex managed sharing, `EmployeeSharingService`). |
| Onboarding Task | Controlled by Parent | Follows the Employee. "Read on master is enough to write", so a Manager or IT user can complete their tasks with only Read on the employee. |
| Onboarding Template | Public Read Only | *Onboarding HR* group: Read/Write (sharing rule). |
| Template Task | Controlled by Parent | Follows the template. |
| Document | **Private** | *Onboarding HR* group: Read/Write (sharing rule). |

Access is recalculated automatically when an employee is created, their Manager changes, or a task is assigned or reassigned. A replaced Manager or previous task owner loses access.

| Permission set | For | Object access |
|---|---|---|
| `Onboarding_Portal_Access` (HR) | HR / onboarding admins (also add them to the *Onboarding HR* group) | Full CRUD on onboarding objects, including templates |
| `Onboarding_Manager_Access` | Managers and other task owners (IT) | Read Employees, read/edit Onboarding Tasks, progress tracker. No template access |

Neither permission set grants View All Records.

**Steps:** Log in as (or use *Login As*) a Manager → the Employees tab shows only the new hires they manage or own a task for.

---

## 1. Task generation on employee creation

**Steps:** Create an Employee (via the HR intake Screen Flow or **New**) with a Department that has an active template.

**Expected:**
- Onboarding Tasks are created from the department's template
- Due Date = Joining Date + the template task's *Days to Complete*
- Each task has an **Assigned To** owner (see *Who owns each task*)
- Employee Status changes from *Offer Accepted* → **In Progress**

Implemented in `EmployeeTrigger` → `EmployeeTriggerHandler` → `OnboardingTaskGenerator` (bulkified: fixed number of queries, one insert).

---

## 2. HR intake Screen Flow

**Steps:** Run **HR Employee Onboarding**.

| Step | What happens |
|---|---|
| 1. New Hire Details | HR enters Name, Email, Department (picklist), Joining Date and Manager (user lookup) |
| *Get Manager* / *Get Active Template* | The flow looks up the Manager's name and **auto-selects the template**: active templates for the department, highest Version first (the same rule the Apex generator uses) |
| 2. Confirm | Shows a summary and the template that will be used, or a warning if the department has no active template. HR can go **Back** to fix anything, then **Submit** |
| *Create Employee* | Creates the Employee record |
| 3. Done | Confirms the hire was added |

Creating the Employee fires `EmployeeTrigger`, so tasks are generated, assigned and emailed exactly the same way whether the employee comes from this flow, the New button, or a data import. The flow only collects and confirms; it doesn't duplicate the generation logic.

---

## 3. Email notifications

- **New tasks:** each task owner gets **one email listing all of their new tasks**, not one email per task. A new hire with 10 tasks owned by HR, IT and the Manager produces 3 emails, one per person.
- **Reminders:** a daily scheduled job (`OnboardingReminderScheduler`) finds tasks still *Not Started* and due in 2 days, and sends each owner one reminder listing them.
- **Reassignment:** the new owner is emailed.

Emails are sent to the owner's User record (`setTargetObjectId`), which doesn't use the org's daily email limit.

**Steps:** Create an employee → check the inboxes of the Manager, the IT Default Assignee and the template owner.

---

## 4. Live progress tracker

The tracker on the Employee page updates without reloading the page:
- **Mark complete** (✓) on a task in the tracker → the bar updates immediately, and the Employee's Status in the page header updates when the last task is completed.
- Change a task's Status in the **Onboarding Tasks related list** (inline edit or Edit) → the tracker updates.
- A **Refresh** button is also available.

`getProgress` is cacheable, so the component calls `refreshApex` when the page's Refresh View runs (`registerRefreshHandler`), when Lightning Data Service reports a change to the employee's tasks (`getRelatedListRecords`), and after its own update (`updateRecord` + `notifyRecordUpdateAvailable`).

---

## 5. Status roll-up

**Steps:** Mark all of an employee's tasks **Completed**.

**Expected:**
- Employee Status = **Onboarded**
- **Onboarded Date** set to today
- Progress tracker at 100%

Implemented in `OnboardingTaskTrigger` → `OnboardingTaskTriggerHandler` → `StatusRollupService`.

---

## 6. Department change

**Steps:**
1. Create an Employee with Department **Sales** → Sales tasks are created.
2. Change Department to **Engineering** → save.
3. Change Department back to **Sales** → save.

**Expected:**
- After step 2: the Sales tasks nobody had started are **removed**, any Sales task already In Progress or Completed is **kept**, and the Engineering tasks are added
- After step 3: the untouched Engineering tasks are removed and the Sales tasks come back, without duplicating any task that was kept

Without the clean-up, tasks for the wrong department would stay open forever and the employee could never reach *Onboarded*. Work that was started is never thrown away, and tasks HR added by hand are never touched. If the new department has no template and everything left is done, the employee rolls up to *Onboarded*.

Each task records the **template task** it came from, so the duplicate guard recognises a task even after someone renames it.

---

## 7. Joining Date change

**Steps:** On an employee with tasks, complete one task, then move the **Joining Date** a week later.

**Expected:**
- Every task that isn't Completed moves **7 days later**
- The completed task keeps its original due date
- Moving the date earlier moves open tasks earlier

Tasks are shifted by the number of days the start date moved (`OnboardingDueDateService`), so a due date HR adjusted by hand keeps its position relative to the start date.

---

## 8. Manager change

**Steps:** Change an employee's **Manager**.

**Expected:**
- Open Manager tasks move to the new Manager, who is emailed
- The new Manager can see the employee; the previous Manager no longer can

---

## 9. Template versioning

Onboarding Template has **Version** and **Active** fields. The generator only uses active templates and selects the **highest version** per department, so a new checklist version can be rolled out without editing the old one or affecting existing employees.

**Steps:** Create a second Engineering template with Version = 2 and a different task list, then create a new Engineering employee → they receive the v2 tasks.

---

## 10. Reports and dashboard

- **HR Onboarding Dashboard**
  - *Open Overdue Tasks by Type*
  - *Average Time-to-Onboard by Department* (`Onboarded_Date__c − Joining_Date__c`)
- The dashboard runs as **the logged-in user**, so each viewer sees only the data their sharing allows. Its folder is shared with the *Onboarding HR* group, not with a named user, so the metadata deploys to any org.

---

## 11. Code quality and tests

- Trigger → handler → service structure; ApexDoc on every class, trigger and method
- No SOQL or DML inside loops
- All metadata on one API version (67.0)

| Test class | Covers |
|---|---|
| `OnboardingTaskGeneratorTest` | Generation, no template, bulk (50 hires), department change clean-up, renamed tasks, hand-made tasks, task owners, Joining Date shifts, Manager change |
| `OnboardingEmailServiceTest` | One email per owner, grouping across hires, reminders, suppression |
| `EmployeeSharingServiceTest` | Manager/owner access, a Manager sees only their own hires, a Manager can complete tasks with Read access |
| `OnboardingTaskTriggerHandlerTest` | Default owners for hand-made tasks, reassignment |
| `StatusRollupServiceTest` | Onboarded roll-up |
| `OnboardingProgressControllerTest` | Tracker data |
| `OnboardingReminderSchedulerTest` | Scheduled reminders |

Run tests:

```
sf apex run test --code-coverage --result-format human --wait 10
```
