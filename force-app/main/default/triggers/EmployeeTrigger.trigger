/**
 * Employee__c trigger. Contains no logic itself; delegates to
 * EmployeeTriggerHandler (task generation, due-date shifts when the Joining
 * Date changes, Manager reassignment, and sharing).
 */
trigger EmployeeTrigger on Employee__c (after insert, after update) {
    if (Trigger.isInsert) {
        EmployeeTriggerHandler.handleAfterInsert(Trigger.new);
    } else if (Trigger.isUpdate) {
        EmployeeTriggerHandler.handleAfterUpdate(Trigger.new, Trigger.oldMap);
    }
}
