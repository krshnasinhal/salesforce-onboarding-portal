// One-time: links tasks created before the Template_Task__c field existed to the
// template task they came from, matched by the Employee's department and the task name.
// Run with:  sf apex run -f scripts/apex/link-existing-tasks.apex
// Tasks that match nothing (hand-made, or from an old department) stay unlinked,
// so a Department change will never remove them.

List<Onboarding_Task__c> tasks = [
    SELECT Id, Name, Employee__r.Department__c
    FROM Onboarding_Task__c
    WHERE Template_Task__c = null
];
Set<String> departments = new Set<String>();
for (Onboarding_Task__c t : tasks) {
    departments.add(t.Employee__r.Department__c);
}

// Highest active template per department, as the generator picks it.
Map<String, Map<String, Id>> templateTaskIdByDeptAndName = new Map<String, Map<String, Id>>();
for (Onboarding_Template__c tmpl : [
    SELECT Department__c, (SELECT Id, Name FROM Template_Tasks__r)
    FROM Onboarding_Template__c
    WHERE Department__c IN :departments AND Active__c = true
    ORDER BY Version__c DESC NULLS LAST
]) {
    if (templateTaskIdByDeptAndName.containsKey(tmpl.Department__c)) {
        continue;
    }
    Map<String, Id> byName = new Map<String, Id>();
    for (Template_Task__c tt : tmpl.Template_Tasks__r) {
        byName.put(tt.Name, tt.Id);
    }
    templateTaskIdByDeptAndName.put(tmpl.Department__c, byName);
}

List<Onboarding_Task__c> toUpdate = new List<Onboarding_Task__c>();
for (Onboarding_Task__c t : tasks) {
    Map<String, Id> byName = templateTaskIdByDeptAndName.get(t.Employee__r.Department__c);
    if (byName != null && byName.containsKey(t.Name)) {
        toUpdate.add(new Onboarding_Task__c(Id = t.Id, Template_Task__c = byName.get(t.Name)));
    }
}
update toUpdate;

System.debug(toUpdate.size() + ' of ' + tasks.size() + ' unlinked tasks linked to their template task.');
