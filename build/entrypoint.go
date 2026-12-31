package main

import(
 "bytes"
 "encoding/xml"
 "fmt"
 "io"
 "os"
 "os/exec"
 "strings"
 "syscall"
)
const bin="/usr/local/bin/syncthing"
const cfg="/syncthing/etc/config.xml"
func fail(s string){fmt.Fprintln(os.Stderr,s);os.Exit(1)}
func pw()string{
 p,f:=os.Getenv("SYNCTHING_PASSWORD"),os.Getenv("SYNCTHING_PASSWORD_FILE")
 if p!=""&&f!=""{fail("choose one Syncthing password source")}
 if f!=""{h,e:=os.Open(f);if e!=nil{fail("cannot open password file")};b,e:=io.ReadAll(io.LimitReader(h,74));c:=h.Close();if e!=nil||c!=nil{fail("cannot read password file")};p=strings.TrimSuffix(string(b),"\n")}
 if len(p)<12||len(p)>72||strings.ContainsAny(p,"\n\r\x00"){fail("first launch requires a 12–72 byte Syncthing password without line breaks")}
 return p
}
func seed(){
 cmd:=exec.Command(bin,"generate","--config=/syncthing/etc","--data=/syncthing/var","--gui-user=admin","--gui-password=-","--no-port-probing")
 cmd.Stdin=strings.NewReader(pw()+"\n")
 cmd.Stdout=os.Stdout;cmd.Stderr=os.Stderr
 if e:=cmd.Run();e!=nil{fail("Syncthing configuration generation failed")}
 b,e:=os.ReadFile(cfg);if e!=nil{fail("cannot read generated config")}
 d:=xml.NewDecoder(bytes.NewReader(b));var out bytes.Buffer;enc:=xml.NewEncoder(&out)
 for{
  t,e:=d.Token();if e==io.EOF{break};if e!=nil{fail("invalid generated XML")}
  if start,ok:=t.(xml.StartElement);ok{
   if start.Name.Local=="folder"{
    for _,a:=range start.Attr{if a.Name.Local=="id"&&a.Value=="default"{for i:=range start.Attr{if start.Attr[i].Name.Local=="path"{start.Attr[i].Value="/syncthing/share"}};break}}
    t=start
   }
   val:="";switch start.Name.Local{case "urAccepted":val="-1";case "urSeen":val="3";case "metricsWithoutAuth":val="false"}
   if val!=""{var old string;if e=d.DecodeElement(&old,&start);e!=nil{fail("invalid generated option")};if e=enc.EncodeElement(val,start);e!=nil{fail("cannot encode generated option")};continue}
  }
  if e=enc.EncodeToken(xml.CopyToken(t));e!=nil{fail("cannot encode generated configuration")}
 }
 if e=enc.Flush();e!=nil{fail("cannot complete generated configuration")}
 f,e:=os.CreateTemp("/syncthing/etc","config-*.xml");if e!=nil{fail("cannot create temporary config")}
 _,e=f.Write(out.Bytes());c:=f.Close();if e!=nil||c!=nil{_ = os.Remove(f.Name());fail("cannot persist generated config")}
 if e=os.Rename(f.Name(),cfg);e!=nil{_ = os.Remove(f.Name());fail("cannot install generated configuration")}
}
func main(){
 if len(os.Args)>1{if e:=syscall.Exec(bin,append([]string{"syncthing"},os.Args[1:]...),os.Environ());e!=nil{fail("cannot execute Syncthing")}}
 if _,e:=os.Stat(cfg);os.IsNotExist(e){seed()}else if e!=nil{fail("cannot inspect Syncthing configuration")}
 b,e:=os.ReadFile(cfg);if e!=nil{fail("cannot read Syncthing configuration")}
 var c struct{GUI struct{User string `xml:"user"`;Password string `xml:"password"`} `xml:"gui"`}
 if e=xml.Unmarshal(b,&c);e!=nil||c.GUI.User==""||c.GUI.Password==""{fail("refusing GUI startup without configured authentication")}
 env:=make([]string,0)
 for _,s:=range os.Environ(){if !strings.HasPrefix(s,"SYNCTHING_PASSWORD=")&&!strings.HasPrefix(s,"SYNCTHING_PASSWORD_FILE=")&&!strings.HasPrefix(s,"SYNCTHING_API_KEY=")&&!strings.HasPrefix(s,"STGUIAPIKEY="){env=append(env,s)}}
 if k:=os.Getenv("SYNCTHING_API_KEY");k!=""{if len(k)<16||len(k)>128||strings.ContainsAny(k,"\r\n\x00"){fail("invalid Syncthing API key")};env=append(env,"STGUIAPIKEY="+k)}
 args:=[]string{"syncthing","serve","--config=/syncthing/etc","--data=/syncthing/var","--no-upgrade","--no-browser","--no-restart","--gui-address=0.0.0.0:8384"}
 if e=syscall.Exec(bin,args,env);e!=nil{fail("cannot start Syncthing")}
}
