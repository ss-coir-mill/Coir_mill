import re

def clean_hr_screen():
    with open('lib/screens/hr_screen.dart', 'r', encoding='utf-8') as f:
        content = f.read()

    # Line 257: ButtonSegment(value: 'Half Day', label: Text('Half Day')),
    content = re.sub(r"\s*ButtonSegment\(value: 'Half Day', label: Text\('Half Day'\)\),", "", content)

    # Line 830: ['Present', 'Half Day', 'Absent'] -> ['Present', 'Absent']
    content = content.replace("['Present', 'Half Day', 'Absent']", "['Present', 'Absent']")
    
    # Line 862: case 'Half Day': icon = Icons.star_half; break; (approx)
    content = re.sub(r"case 'Half Day':[\s\S]*?break;", "", content)

    # Color logic:
    # (s == 'Present'? Colors.green.shade400 : s == 'Half Day'? Colors.orange.shade400 : Colors.red.shade400)
    content = content.replace("s == 'Present'? Colors.green.shade400 : s == 'Half Day'? Colors.orange.shade400 : Colors.red.shade400", "s == 'Present'? Colors.green.shade400 : Colors.red.shade400")
    
    content = content.replace("s == 'Present'? Colors.green : s == 'Half Day'? Colors.orange : Colors.red", "s == 'Present'? Colors.green : Colors.red")
    
    content = content.replace("s == 'Present'? Colors.green.shade700 : s == 'Half Day'? Colors.orange.shade700 : Colors.red.shade700", "s == 'Present'? Colors.green.shade700 : Colors.red.shade700")

    # Line 979: } else if (status == 'Half Day') { payableDays = 0.5; }
    content = re.sub(r"\} else if \(status == 'Half Day'\) \{[\s\S]*?\} else if \(status == 'Absent'\)", "} else if (status == 'Absent')", content)

    with open('lib/screens/hr_screen.dart', 'w', encoding='utf-8') as f:
        f.write(content)
        
def clean_api_service():
    with open('lib/services/api_service.dart', 'r', encoding='utf-8') as f:
        content = f.read()

    # status == 'Half Day' checks in getEmployeeAttendanceSummary or similar
    content = re.sub(r"\} else if \(status == 'Half Day'\) \{[\s\S]*?\} else if \(status == 'Absent'\)", "} else if (status == 'Absent')", content)
    
    # if (status == 'Present' || status == 'Half Day' || status == 'Overtime')
    content = content.replace("status == 'Present' || status == 'Half Day' || status == 'Overtime'", "status == 'Present' || status == 'Overtime'")
    
    # other Half day assignments:
    content = re.sub(r"\} else if \(status == 'Half Day'\) \{[\s\S]*?\} else if \(status == 'Present'\)", "} else if (status == 'Present')", content)
    
    # Let's just be careful, I will manually inspect if anything was missed using regex.
    # To be safe, I'll use a broader regex for `} else if (status == 'Half Day') { ... }`
    content = re.sub(r"else if\s*\(status\s*==\s*'Half Day'\)\s*\{[^\}]*\}", "", content)

    with open('lib/services/api_service.dart', 'w', encoding='utf-8') as f:
        f.write(content)

if __name__ == "__main__":
    clean_hr_screen()
    clean_api_service()
    print("Done")
