%let viya_url=%sysfunc(getoption(SERVICESBASEURL));
%let folder_path=/Public;
%let out=work.contentInventory;

proc python;
submit;

import os
import requests
import csv
import urllib3
import traceback

# -------------------------------------------------------------------
# SAS Viya Content Folder Inventory Crawler
#
# Purpose:
# Recursively crawl SAS Content folders and write non-folder content
# objects to a CSV inventory file.
#
# Execution mode:
# Internal execution from SAS Studio / PROC PYTHON.
#
# Authentication:
# Uses SAS_SERVICES_TOKEN from the active Viya compute session.
# -------------------------------------------------------------------

# -------------------------------------------------------------------
# Configuration
# -------------------------------------------------------------------

viya_url = SAS.symget("viya_url")
folder_path = SAS.symget("folder_path")
parent_path = folder_path.rstrip("/").rsplit("/", 1)[0]
startFolderPath = "/folders/folders/"
output_file_name = "/tmp/viya_content_inventory.csv"
page_limit = 100

urllib3.disable_warnings(urllib3.exceptions.InsecureRequestWarning)

allMemberResults = []

try:
    token = os.environ.get("SAS_SERVICES_TOKEN")

    if not token:
        raise Exception("SAS_SERVICES_TOKEN was not found.")

    access_token = "Bearer " + token

    headers = {
        "Authorization": access_token,
        "Accept": "application/json"
    }

    url = viya_url + "/folders/folders/@item"

    response = requests.get(
        url,
        headers=headers,
        params={"path": folder_path},
        timeout=30
    )

    print("HTTP Status:", response.status_code)

    if response.status_code == 200:
        folder = response.json()

        print("Folder Path:", folder_path)
        print("Folder Name:", folder.get("name"))
        print("Folder ID:", folder.get("id"))
        print("Member Count:", folder.get("memberCount"))
        startFolderPath = "/folders/folders/" + folder.get("id")
    else:
        print("Error:", response.text[:1000])

    def getResource(folderUri):
        url = viya_url + folderUri
        r = requests.get(url, headers=headers, verify=False)

        if r.status_code != 200:
            raise Exception("Failed to get folder resource")

        return r.json()

    def getMembers(folderUri, start, limit):
        url = viya_url + folderUri + "/members?start=" + str(start) + "&limit=" + str(limit)
        r = requests.get(url, headers=headers, verify=False)

        if r.status_code != 200:
            raise Exception("Failed to get folder members")

        return r.json()

    def getContentSize(eachMember):

        uri = eachMember.get("uri", "")

        if not uri.startswith("/files/files/"):
            return None

        url = viya_url + uri

        response = requests.get(
            url,
            headers=headers,
            verify=False,
            timeout=30
        )

        if response.status_code == 200:
            return response.json().get("size")

        return None

    def writeToList(eachMember, folderName, contentPath):
        memberResult = {
            "contentType": eachMember.get("contentType"),
            "contentName": eachMember.get("name"),
            "folderName": folderName,
            "parentFolderUri": eachMember.get("parentFolderUri"),
            "contentUri": eachMember.get("uri"),
            "contentPath": contentPath,
            "createdBy": eachMember.get("createdBy"),
            "modifiedBy": eachMember.get("modifiedBy"),
            "creationTimeStamp": eachMember.get("creationTimeStamp"),
            "modifiedTimeStamp": eachMember.get("modifiedTimeStamp"),
            "contentSize": getContentSize(eachMember)
        }

        return memberResult

    def makeListOfPackages(folderUri, parentPath=None):
        res = getResource(folderUri)

        folderName = res.get("name")
        memberCount = res.get("memberCount", 0)

        if parentPath:
            currentFolderPath = parentPath + "/" + folderName
        else:
            currentFolderPath = folderName

        if memberCount == 0:
            return

        start = 0

        while start < memberCount:
            response = getMembers(folderUri, start, page_limit)
            members = response.get("items", [])

            for eachMember in members:
                contentType = eachMember.get("contentType")
                contentName = eachMember.get("name")
                memberUri = eachMember.get("uri")
                memberPath = currentFolderPath + "/" + contentName

                if contentType != "folder":
                    memberResult = writeToList(
                        eachMember, folderName, memberPath
                    )
                    allMemberResults.append(memberResult)
                else:
                    makeListOfPackages(memberUri, currentFolderPath)

            start += page_limit

    makeListOfPackages(startFolderPath, parent_path)

    work_dir = os.environ.get("SAS_WORK")

    if not work_dir:
        work_dir = os.getcwd()

    file_path = work_dir + "/" + output_file_name
    file_path = output_file_name

    with open(file_path, "w", newline="") as c:
        writer = csv.writer(c)

        writer.writerow([
            "contentType",
            "contentName",
            "folderName",
            "parentFolderUri",
            "contentUri",
            "contentPath",
            "createdBy",
            "modifiedBy",
            "creationTimeStamp",
            "modifiedTimeStamp",
            "contentSize"
        ])

        for eachMember in allMemberResults:
            writer.writerow([
                eachMember["contentType"],
                eachMember["contentName"],
                eachMember["folderName"],
                eachMember["parentFolderUri"],
                eachMember["contentUri"],
                eachMember["contentPath"],
                eachMember["createdBy"],
                eachMember["modifiedBy"],
                eachMember["creationTimeStamp"],
                eachMember["modifiedTimeStamp"],
                eachMember["contentSize"]
            ])

except Exception as e:
    print(str(e))

endsubmit;
quit;

/* Optional: Import the CSV into a SAS dataset */

proc import datafile="/tmp/viya_content_inventory.csv"
    out=&out
    dbms=csv
    replace;
    guessingrows=max;
run;


proc print data=&out(obs=20);
run;
