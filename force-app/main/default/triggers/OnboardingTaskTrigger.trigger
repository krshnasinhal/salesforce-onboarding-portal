/**
 * Onboarding_Task__c trigger. Contains no logic itself; delegates to
 * OnboardingTaskTriggerHandler (default task owner, In Progress status,
 * sharing, task emails, and Onboarded roll-up when tasks are completed).
 */
trigger OnboardingTaskTrigger on Onboarding_Task__c (before insert, after insert, after update) {
    if (Trigger.isBefore && Trigger.isInsert) {
        OnboardingTaskTriggerHandler.handleBeforeInsert(Trigger.new);
    } else if (Trigger.isAfter && Trigger.isInsert) {
        OnboardingTaskTriggerHandler.handleAfterInsert(Trigger.new);
    } else if (Trigger.isAfter && Trigger.isUpdate) {
        OnboardingTaskTriggerHandler.handleAfterUpdate(Trigger.new, Trigger.oldMap);
    }
}
