// One-time backfill after deploying task owners + Private sharing.
// Run with:  sf apex run -f scripts/apex/backfill-onboarding.apex
//
// 1. Gives every existing task without an owner one, using the same rule as
//    new tasks (Manager tasks -> Employee's Manager, others -> you).
// 2. Rebuilds Employee sharing so Managers and task owners can see their new hires.
// No emails are sent.

OnboardingEmailService.suppressEmails = true;

List<Onboarding_Task__c> tasks = [
    SELECT Id, Task_Type__c, Employee__r.Manager__c
    FROM Onboarding_Task__c
    WHERE Assigned_To__c = null
];
for (Onboarding_Task__c t : tasks) {
    t.Assigned_To__c = (t.Task_Type__c == 'Manager' && t.Employee__r.Manager__c != null)
        ? t.Employee__r.Manager__c
        : UserInfo.getUserId();
}
update tasks;

Set<Id> employeeIds = new Map<Id, Employee__c>([SELECT Id FROM Employee__c]).keySet();
EmployeeSharingService.recalculate(employeeIds);

System.debug(tasks.size() + ' tasks given an owner; sharing rebuilt for ' + employeeIds.size() + ' employees.');
