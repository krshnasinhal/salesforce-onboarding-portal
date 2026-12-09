/**
 * Handles Employee__c trigger events (called from EmployeeTrigger):
 *  - after insert: generates onboarding tasks and shares the record with the
 *    Manager and task assignees.
 *  - after update:
 *      * Joining Date moved      -> shifts open tasks' due dates by the same number of days
 *      * Department changed      -> removes the old department's tasks that are still
 *                                   Not Started, then adds the new department's tasks.
 *                                   Tasks already In Progress or Completed are kept.
 *      * Manager changed         -> moves open Manager tasks to the new Manager and
 *                                   recalculates sharing
 */
public with sharing class EmployeeTriggerHandler {

    /**
     * After-insert handler.
     *
     * @param newEmployees Inserted Employee__c records (Trigger.new)
     */
    public static void handleAfterInsert(List<Employee__c> newEmployees) {
        OnboardingTaskGenerator.generateTasksForEmployees(newEmployees);
        EmployeeSharingService.recalculate(new Map<Id, Employee__c>(newEmployees).keySet());
    }

    /**
     * After-update handler. Only Employees whose Joining Date, Department or
     * Manager actually changed are processed, so unrelated edits (including
     * the Status updates made by the task automation) do nothing here.
     *
     * @param newEmployees Updated Employee__c records (Trigger.new)
     * @param oldMap       Previous versions of the same records (Trigger.oldMap)
     */
    public static void handleAfterUpdate(List<Employee__c> newEmployees, Map<Id, Employee__c> oldMap) {
        Map<Id, Integer> dayShiftByEmployee = new Map<Id, Integer>();
        Map<Id, Employee__c> needTasks = new Map<Id, Employee__c>();
        Map<Id, Employee__c> managerChanged = new Map<Id, Employee__c>();

        for (Employee__c emp : newEmployees) {
            Employee__c oldEmp = oldMap.get(emp.Id);

            // Joining Date is a required field, so both values are always set.
            if (emp.Joining_Date__c != oldEmp.Joining_Date__c) {
                dayShiftByEmployee.put(emp.Id, oldEmp.Joining_Date__c.daysBetween(emp.Joining_Date__c));
            }
            if (emp.Department__c != oldEmp.Department__c) {
                needTasks.put(emp.Id, emp);
            }
            if (emp.Manager__c != oldEmp.Manager__c) {
                managerChanged.put(emp.Id, emp);
            }
        }

        // Shift existing tasks first, so tasks generated below (which already
        // use the new Joining Date) are not shifted a second time.
        if (!dayShiftByEmployee.isEmpty()) {
            OnboardingDueDateService.shiftDueDates(dayShiftByEmployee);
        }
        if (!needTasks.isEmpty()) {
            removeUntouchedTasksFromOldDepartment(needTasks.values(), oldMap);
            OnboardingTaskGenerator.generateTasksForEmployees(needTasks.values());
            // Removed tasks may have been someone's only link to the Employee, and
            // the remaining tasks may now all be Completed.
            EmployeeSharingService.recalculate(needTasks.keySet());
            StatusRollupService.rollupEmployeeStatus(needTasks.keySet());
        }
        if (!managerChanged.isEmpty()) {
            reassignManagerTasks(managerChanged.values(), oldMap);
            EmployeeSharingService.recalculate(managerChanged.keySet());
        }
    }

    /**
     * Moves open Manager-type tasks that were assigned to the old Manager over
     * to the new Manager. Tasks someone deliberately assigned to another user
     * are left alone. The task trigger then emails the new Manager.
     *
     * @param employees Employees whose Manager changed
     * @param oldMap    Previous versions of the Employees
     */
    private static void reassignManagerTasks(List<Employee__c> employees, Map<Id, Employee__c> oldMap) {
        Map<Id, Employee__c> byId = new Map<Id, Employee__c>(employees);
        List<Onboarding_Task__c> toUpdate = new List<Onboarding_Task__c>();
        for (Onboarding_Task__c t : [
            SELECT Id, Employee__c, Assigned_To__c
            FROM Onboarding_Task__c
            WHERE Employee__c IN :byId.keySet()
              AND Task_Type__c = 'Manager'
              AND Status__c != 'Completed'
        ]) {
            Employee__c emp = byId.get(t.Employee__c);
            Id oldManager = oldMap.get(emp.Id).Manager__c;
            if (emp.Manager__c != null && (t.Assigned_To__c == null || t.Assigned_To__c == oldManager)) {
                toUpdate.add(new Onboarding_Task__c(Id = t.Id, Assigned_To__c = emp.Manager__c));
            }
        }
        if (!toUpdate.isEmpty()) {
            // System mode: an automatic consequence of the Manager change the user just made.
            update as system toUpdate;
        }
    }

    /**
     * When HR corrects an Employee's Department, deletes the tasks that came
     * from the OLD department's template and that nobody has started. Without
     * this, those tasks would stay open forever and the Employee could never
     * reach Onboarded. Tasks that are In Progress or Completed are kept, so no
     * work is lost, and tasks HR added by hand (no template link) are never touched.
     *
     * @param employees Employees whose Department changed
     * @param oldMap    Previous versions of the Employees
     */
    private static void removeUntouchedTasksFromOldDepartment(List<Employee__c> employees, Map<Id, Employee__c> oldMap) {
        Map<Id, String> oldDepartmentByEmployee = new Map<Id, String>();
        for (Employee__c emp : employees) {
            oldDepartmentByEmployee.put(emp.Id, oldMap.get(emp.Id).Department__c);
        }
        List<Onboarding_Task__c> toDelete = new List<Onboarding_Task__c>();
        for (Onboarding_Task__c t : [
            SELECT Id, Employee__c, Template_Task__r.Onboarding_Template__r.Department__c
            FROM Onboarding_Task__c
            WHERE Employee__c IN :oldDepartmentByEmployee.keySet()
              AND Status__c = 'Not Started'
              AND Template_Task__c != null
        ]) {
            String taskDepartment = t.Template_Task__r.Onboarding_Template__r.Department__c;
            if (taskDepartment != null && taskDepartment == oldDepartmentByEmployee.get(t.Employee__c)) {
                toDelete.add(t);
            }
        }
        if (!toDelete.isEmpty()) {
            // System mode: an automatic consequence of the Department change the user just made.
            delete as system toDelete;
        }
    }
}
