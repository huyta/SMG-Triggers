var NRIC = msg['PID']['PID.3']['PID.3.1'].toString();
channelMap.put('NRIC', NRIC);

var Patient_Name = msg['PID']['PID.5']['PID.5.1'].toString();
channelMap.put('Patient_Name', Patient_Name);

var PatientDOB = msg['PID']['PID.7']['PID.7.1'].toString();
PatientDOB = DateUtil.convertDate("yyyyMMdd", "yyyy-MM-dd", PatientDOB);
channelMap.put('PatientDOB', PatientDOB);

var AccessionNumber = msg['OBR']['OBR.3']['OBR.3.1'].toString();
channelMap.put('AccessionNumber', AccessionNumber);

var Studyperformed = msg['OBR']['OBR.4']['OBR.4.2'].toString();
channelMap.put('Studyperformed', Studyperformed);

var DateOfService = msg['OBR']['OBR.36']['OBR.36.1'].toString();
DateOfService = DateUtil.convertDate("yyyyMMddhhmmss", "yyyy-MM-dd", DateOfService) + 'T' + DateUtil.convertDate("yyyyMMddHHmmss", "HH:mm:ss", DateOfService);
channelMap.put('DateOfService', DateOfService);

var Sex = msg['PID']['PID.8']['PID.8.1'].toString();
channelMap.put('Sex', Sex);

var ReferringPhysicianName = msg['PV1']['PV1.8']['PV1.8.2'].toString();
channelMap.put('ReferringPhysicianName', ReferringPhysicianName);

var SignedBy = msg['OBR']['OBR.31']['OBR.31.1'].toString();
channelMap.put('SignedBy', SignedBy);

var Phone = msg['PID']['PID.13']['PID.13.2'].toString();
channelMap.put('Phone', Phone);