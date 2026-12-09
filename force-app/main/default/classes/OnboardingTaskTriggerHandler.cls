/**
 * Handles Onboarding_Task__c trigger events (called from OnboardingTaskTrigger):
 *  - before insert: makes sure every task has an Assigned_To__c owner.
 *  - after insert: flips the parent Employee to "In Progress", shares the
 *    Employee with the new assignees, and emails each assignee ONE summary
 *    of their new tasks.
 *  - after update: when a task is marked Completed, re-checks whether ALL of
 *    the Employee's tasks are Completed (-> "Onboarded"); when a task is
 *    reassigned, updates sharing and emails the new assignee.
 */
public with sharing class OnboardingTaskTriggerHandler {

    /**
     * Before-insert handler. Tasks created by the generator already have an
     * owner; this covers tasks HR creates by hand without one. Manager tasks
     * default to the Employee's Manager, anything else to the user creating it.
     *
     * @param newTasks Onboarding_Task__c records about to be inserted (Trigger.new)
     */
    public static void handleBeforeInsert(List<Onboarding_Task__c> newTasks) {
        Set<Id> employeeIds = new Set<Id>();
        for (Onboarding_Task__c t : newTasks) {
            if (t.Assigned_To__c == null) {
                employeeIds.add(t.Employee__c);
            }
        }
        if (employeeIds.isEmpty()) {
            return;
        }
        Map<Id, Employee__c> employees = new Map<Id, Employee__c>([
            SELECT Id, Manager__c FROM Employee__c WHERE Id IN :employeeIds
        ]);
        for (Onboarding_Task__c t : newTasks) {
            if (t.Assigned_To__c != null) {
                continue;
            }
            Employee__c emp = employees.get(t.Employee__c);
            t.Assigned_To__c = (t.Task_Type__c == 'Manager' && emp != null && emp.Manager__c != null)
                ? emp.Manager__c
                : UserInfo.getUserId();
        }
    }

    /**
     * After-insert handler.
     *
     * @param newTasks Newly inserted Onboarding_Task__c records (Trigger.new)
     */
    public static void handleAfterInsert(List<Onboarding_Task__c> newTasks) {
        Set<Id> employeeIds = new Set<Id>();
        for (Onboarding_Task__c t : newTasks) {
            employeeIds.add(t.Employee__c);
        }

        markEmployeesInProgress(employeeIds);
        EmployeeSharingService.recalculate(employeeIds);
        OnboardingEmailService.sendTaskAssignedEmails(newTasks);
    }

    /**
     * After-update handler. Edits that neither complete nor reassign a task
     * are ignored.
     *
     * @param newTasks Updated Onboarding_Task__c records (Trigger.new)
     * @param oldMap   Previous versions of the same records (Trigger.oldMap)
     */
    public static void handleAfterUpdate(List<Onboarding_Task__c> newTasks, Map<Id, Onboarding_Task__c> oldMap) {
        Set<Id> employeeIdsToRollup = new Set<Id>();
        Set<Id> employeeIdsToReshare = new Set<Id>();
        List<Onboarding_Task__c> reassigned = new List<Onboarding_Task__c>();

        for (Onboarding_Task__c t : newTasks) {
            Onboarding_Task__c oldTask = oldMap.get(t.Id);
            if (t.Status__c == 'Completed' && oldTask.Status__c != 'Completed') {
                employeeIdsToRollup.add(t.Employee__c);
            }
            if (t.Assigned_To__c != oldTask.Assigned_To__c) {
                employeeIdsToReshare.add(t.Employee__c);
                if (t.Assigned_To__c != null && t.Status__c != 'Completed') {
                    reassigned.add(t);
                }
            }
        }
        if (!employeeIdsToRollup.isEmpty()) {
            StatusRollupService.rollupEmployeeStatus(employeeIdsToRollup);
        }
        if (!employeeIdsToReshare.isEmpty()) {
            EmployeeSharingService.recalculate(employeeIdsToReshare);
        }
        if (!reassigned.isEmpty()) {
            OnboardingEmailService.sendTaskAssignedEmails(reassigned);
        }
    }

    /**
     * Sets Status to "In Progress" for the given Employees, but only those
     * still at "Offer Accepted", so Employees already in progress or onboarded
     * are not moved backwards.
     *
     * @param employeeIds Ids of Employees that just received tasks
     */
    private static void markEmployeesInProgress(Set<Id> employeeIds) {
        if (employeeIds.isEmpty()) {
            return;
        }
        List<Employee__c> employeesToUpdate = new List<Employee__c>();
        for (Employee__c emp : [
            SELECT Id, Status__c FROM Employee__c
            WHERE Id IN :employeeIds AND Status__c = 'Offer Accepted'
        ]) {
            emp.Status__c = 'In Progress';
            employeesToUpdate.add(emp);
        }
        if (!employeesToUpdate.isEmpty()) {
            // System mode: Status is managed by the automation, not edited by the user.
            update as system employeesToUpdate;
        }
    }
}
