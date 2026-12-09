/**
 * Generates Onboarding_Task__c records for Employee__c records by matching
 * each Employee's Department to an Onboarding_Template__c and cloning its
 * Template_Task__c children.
 *
 * Called by EmployeeTriggerHandler on insert and when an Employee's
 * Department changes.
 *
 * Bulk-safe: handles any number of Employees in a single trigger invocation
 * with a fixed number of SOQL queries and one DML statement.
 *
 * Template selection: when a Department has more than one template, only
 * Active templates are considered and the highest Version__c wins, so
 * templates can evolve without breaking historical data.
 *
 * Task owner: every generated task gets an Assigned_To__c user (see
 * resolveAssignee), who receives the task emails.
 *
 * Duplicate guard: each task records the template task it came from
 * (Template_Task__c), and a template task is never cloned twice for the same
 * Employee, even if someone has renamed the task since. Older tasks created
 * before this link existed are matched by name instead.
 */
public with sharing class OnboardingTaskGenerator {

    /**
     * For each Employee with a Department that has a matching active template
     * and a Joining Date, generates the corresponding Onboarding_Task__c
     * records (skipping any the Employee already has) and inserts them in a
     * single DML statement.
     *
     * @param employees Employee__c records to process (from trigger context)
     */
    public static void generateTasksForEmployees(List<Employee__c> employees) {
        // 1. Collect distinct departments from the incoming Employees.
        Set<String> departments = new Set<String>();
        for (Employee__c emp : employees) {
            if (String.isNotBlank(emp.Department__c)) {
                departments.add(emp.Department__c);
            }
        }
        if (departments.isEmpty()) {
            return;
        }

        // 2. Resolve one template per Department: Active only, highest Version__c first.
        Map<String, Onboarding_Template__c> templateByDepartment =
            new Map<String, Onboarding_Template__c>();
        for (Onboarding_Template__c tmpl : [
            SELECT Id, OwnerId, Department__c, Active__c, Version__c,
                   (SELECT Id, Name, Task_Type__c, Days_to_Complete__c, Default_Assignee__c
                    FROM Template_Tasks__r)
            FROM Onboarding_Template__c
            WHERE Department__c IN :departments
              AND Active__c = true
            ORDER BY Version__c DESC NULLS LAST
        ]) {
            // First (highest active version) per Department wins.
            if (!templateByDepartment.containsKey(tmpl.Department__c)) {
                templateByDepartment.put(tmpl.Department__c, tmpl);
            }
        }

        // 3. Find which template tasks each Employee already has a task for, so a
        //    Department change doesn't recreate them. Tasks from before the
        //    Template_Task__c link existed are matched by name instead.
        Set<Id> employeeIds = new Set<Id>();
        for (Employee__c emp : employees) {
            employeeIds.add(emp.Id);
        }
        Map<Id, Set<Id>> existingTemplateTaskIdsByEmployee = new Map<Id, Set<Id>>();
        Map<Id, Set<String>> unlinkedTaskNamesByEmployee = new Map<Id, Set<String>>();
        for (Onboarding_Task__c existing : [
            SELECT Name, Employee__c, Template_Task__c
            FROM Onboarding_Task__c
            WHERE Employee__c IN :employeeIds
        ]) {
            if (existing.Template_Task__c != null) {
                if (!existingTemplateTaskIdsByEmployee.containsKey(existing.Employee__c)) {
                    existingTemplateTaskIdsByEmployee.put(existing.Employee__c, new Set<Id>());
                }
                existingTemplateTaskIdsByEmployee.get(existing.Employee__c).add(existing.Template_Task__c);
            } else {
                if (!unlinkedTaskNamesByEmployee.containsKey(existing.Employee__c)) {
                    unlinkedTaskNamesByEmployee.put(existing.Employee__c, new Set<String>());
                }
                unlinkedTaskNamesByEmployee.get(existing.Employee__c).add(existing.Name);
            }
        }

        // 4. Build tasks for each Employee whose Department has a template, skipping duplicates.
        List<Onboarding_Task__c> tasksToInsert = new List<Onboarding_Task__c>();

        for (Employee__c emp : employees) {
            Onboarding_Template__c tmpl = templateByDepartment.get(emp.Department__c);
            if (tmpl == null || tmpl.Template_Tasks__r == null || tmpl.Template_Tasks__r.isEmpty()) {
                continue; // no active template for this department yet
            }
            if (emp.Joining_Date__c == null) {
                continue; // can't compute a Due Date without a Joining Date
            }

            Set<Id> hasTemplateTasks = existingTemplateTaskIdsByEmployee.containsKey(emp.Id)
                ? existingTemplateTaskIdsByEmployee.get(emp.Id)
                : new Set<Id>();
            Set<String> hasUnlinkedNames = unlinkedTaskNamesByEmployee.containsKey(emp.Id)
                ? unlinkedTaskNamesByEmployee.get(emp.Id)
                : new Set<String>();

            for (Template_Task__c templateTask : tmpl.Template_Tasks__r) {
                if (hasTemplateTasks.contains(templateTask.Id) || hasUnlinkedNames.contains(templateTask.Name)) {
                    continue; // already has this task, don't duplicate
                }
                Integer daysToComplete = templateTask.Days_to_Complete__c != null
                    ? Integer.valueOf(templateTask.Days_to_Complete__c) : 0;
                tasksToInsert.add(new Onboarding_Task__c(
                    Name = templateTask.Name,
                    Task_Type__c = templateTask.Task_Type__c,
                    Status__c = 'Not Started',
                    Employee__c = emp.Id,
                    Template_Task__c = templateTask.Id,
                    Due_Date__c = emp.Joining_Date__c.addDays(daysToComplete),
                    Assigned_To__c = resolveAssignee(templateTask, tmpl, emp)
                ));
            }
        }

        if (!tasksToInsert.isEmpty()) {
            // System mode: tasks are created by the automation, so the HR user
            // creating the Employee doesn't need Create access on tasks.
            insert as system tasksToInsert;
        }
    }

    /**
     * Decides who owns a generated task:
     *  1. Manager-type tasks go to the Employee's Manager.
     *  2. Otherwise, the template task's Default Assignee (e.g. the IT admin).
     *  3. Otherwise, the template's owner (the HR user who maintains it).
     *
     * @param templateTask Template task being cloned
     * @param tmpl         Template the task belongs to
     * @param emp          Employee the task is for
     * @return Id of the User to assign the task to
     */
    @TestVisible
    private static Id resolveAssignee(Template_Task__c templateTask, Onboarding_Template__c tmpl, Employee__c emp) {
        if (templateTask.Task_Type__c == 'Manager' && emp.Manager__c != null) {
            return emp.Manager__c;
        }
        if (templateTask.Default_Assignee__c != null) {
            return templateTask.Default_Assignee__c;
        }
        return tmpl.OwnerId;
    }
}
