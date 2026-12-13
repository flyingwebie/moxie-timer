#!/usr/bin/env python3
"""Render normalized FWS time records; does not connect to FWS or mutate records."""
import argparse, calendar, json, math
from collections import defaultdict
from datetime import datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo
from xml.sax.saxutils import escape

ASSETS=Path(__file__).resolve().parents[1]/'assets'
ZONE=ZoneInfo('Europe/Dublin')

def period(month, day):
    year, mon=map(int,month.split('-'))
    if not 1<=day<=31: raise ValueError('Payment day must be 1..31')
    end=datetime(year,mon,min(day,calendar.monthrange(year,mon)[1]),tzinfo=ZONE)
    py,pm=(year-1,12) if mon==1 else (year,mon-1)
    start=datetime(py,pm,min(day,calendar.monthrange(py,pm)[1]),tzinfo=ZONE)
    return start,end

def timestamp(value):
    dt=datetime.fromisoformat(value.replace('Z','+00:00'))
    if dt.tzinfo is None: raise ValueError('Entry timestamps require a timezone')
    return dt

def main():
    ap=argparse.ArgumentParser()
    ap.add_argument('--month',required=True,help='End month: YYYY-MM')
    ap.add_argument('--payment-day',type=int,required=True)
    ap.add_argument('--period-only',action='store_true')
    ap.add_argument('--client');ap.add_argument('--data',type=Path);ap.add_argument('--output',type=Path)
    ap.add_argument('--as-of')
    ap.add_argument('--first-day')
    ap.add_argument('--through')
    args=ap.parse_args();start,end=period(args.month,args.payment_day)
    if args.first_day or args.through:
        if not (args.first_day and args.through): ap.error('Both date bounds are required')
        start=datetime.strptime(args.first_day,'%Y-%m-%d').replace(tzinfo=ZONE)
        end=datetime.strptime(args.through,'%Y-%m-%d').replace(tzinfo=ZONE)+timedelta(days=1)
        if end<=start: ap.error('Invalid reporting period')
    if args.period_only:
        print(json.dumps({'earliest':start.astimezone(ZoneInfo('UTC')).isoformat(),'latest':(end.astimezone(ZoneInfo('UTC'))-timedelta(microseconds=1)).isoformat(),'endExclusive':end.isoformat()}));return
    if not all([args.client,args.data,args.output]): ap.error('--client, --data and --output are required')
    data=json.loads(args.data.read_text());entries=[];seen=set()
    for e in data['timeEntries']:
        if e['id'] in seen: raise ValueError('Duplicate entry ID: '+e['id'])
        seen.add(e['id'])
        if not e.get('timerEnd'): raise ValueError('Running entry: '+e['id'])
        seconds=e['durationSeconds']
        if not isinstance(seconds,(float,int)) or not math.isfinite(seconds) or seconds<0: raise ValueError('Invalid duration')
        if not start<=timestamp(e['timerStart'])<end: raise ValueError('Entry outside cycle: '+e['id'])
        entries.append(e)
    entries.sort(key=lambda e:timestamp(e['timerStart']))
    meta={p['id']:p for p in data.get('projects',[])}
    groups=defaultdict(list)
    for e in entries: groups[e.get('projectId') or '__none__'].append(e)
    from reportlab.pdfgen import canvas
    from reportlab.pdfbase import pdfmetrics
    from reportlab.pdfbase.ttfonts import TTFont
    from reportlab.lib.colors import HexColor
    from reportlab.platypus import SimpleDocTemplate, Paragraph, Spacer, Table, TableStyle, PageBreak, Flowable, KeepTogether
    from reportlab.lib.styles import ParagraphStyle
    for n,f in [('Body','inter-400.ttf'),('Bold','inter-600.ttf'),('Display','manrope-800.ttf')]: pdfmetrics.registerFont(TTFont(n,str(ASSETS/f)))
    ink='#17150f';soft='#57504a';orange='#d23800';red='#b42336'
    style=ParagraphStyle('body',fontName='Body',fontSize=9,leading=12,textColor=HexColor(ink),spaceAfter=4)
    def para(s,size=9,font='Body',color=ink):
        return Paragraph(escape(str(s)),ParagraphStyle('p',parent=style,fontName=font,fontSize=size,leading=size*1.3,textColor=HexColor(color)))
    total=sum(e['durationSeconds'] for e in entries)/3600
    asof=datetime.fromisoformat(args.as_of).date() if args.as_of else datetime.now(ZONE).date()
    label=end.strftime('%B %Y')
    last=end-timedelta(days=1) if args.through else end
    if args.through: label='Custom dates'
    start_month=start.strftime('%B' if start.year==last.year else '%B %Y')
    dates=f'{start.day} {start_month} to {last.day} {last:%B %Y}'
    class NumberedCanvas(canvas.Canvas):
        def __init__(self,*a,**kw): super().__init__(*a,**kw);self.states=[]
        def showPage(self): self.states.append(dict(self.__dict__));self._startPage()
        def save(self):
            states=self.states[:]
            for state in states:
                self.__dict__.update(state)
                self.setFillColor(HexColor(orange));self.setFont('Bold',8);self.drawString(42,35,'FLYING WEB SOLUTIONS')
                self.setFillColor(HexColor(soft));self.setFont('Body',8);self.drawString(330,35,'www.flyingweb.ie');self.drawRightString(553,35,f'{self._pageNumber} / {len(states)}')
                super().showPage()
            super().save()
    def page(c,doc):
        c.saveState();c.setFillColor(HexColor('#faf8f3'));c.rect(0,0,596,842,fill=1,stroke=0)
        c.setFillColor(HexColor(orange));c.rect(0,830,596,12,fill=1,stroke=0)
        c.drawImage(str(ASSETS/'logo.png'),42,744,width=214,height=49,mask='auto')
        c.setFillColor(HexColor(orange));c.setFont('Bold',9);c.drawString(403,775,'CLIENT TIME REPORT')
        c.setFillColor(HexColor(ink));c.setFont('Body',9);c.drawString(403,757,label)
        c.setStrokeColor(HexColor('#ded8ce'));c.line(42,723,553,723);c.line(42,55,553,55);c.restoreState()
    class Chart(Flowable):
        def __init__(self,segments,scale,marker=None,axis=False):
            super().__init__();self.width=511;self.height=42 if axis else 30;self.segments=segments;self.scale=max(scale,0.01);self.marker=marker;self.axis=axis
        def draw(self):
            c=self.canv;y=self.height-20;c.saveState();p=c.beginPath();p.roundRect(0,y,511,16,5);c.clipPath(p,stroke=0,fill=0)
            c.setFillColor(HexColor('#ebe5d9'));c.rect(0,y,511,16,fill=1,stroke=0);x=0
            for value,color in self.segments:
                w=511*value/self.scale;c.setFillColor(HexColor(color));c.rect(x,y,w,16,fill=1,stroke=0);x+=w
            c.restoreState()
            if self.marker is not None:
                x=511*self.marker/self.scale;c.setStrokeColor(HexColor(ink));c.setLineWidth(.6);c.line(x,y-3,x,y+20)
            if self.axis:
                c.setFont('Body',7);c.setFillColor(HexColor(soft))
                for i in range(5):
                    value=self.scale*i/4;x=511*i/4
                    if i==4:c.drawRightString(x,y-13,f'{value:g}h')
                    else:c.drawString(x,y-13,f'{value:g}h')
    story=[para(args.client,28,'Display'),Spacer(1,7),para(dates,13,'Bold')]
    if data.get('includedProjects'):
        story.append(para('Included work · ' + ', '.join(data['includedProjects']),10,'Bold',soft))
    status='Interim report | ' if asof<end.date() else ''
    story += [para(status+f'Prepared {asof:%d %B %Y}',9,color=soft),Spacer(1,18)]
    stats=Table([[para('RECORDED TIME',8,color=soft),para('TIME ENTRIES',8,color=soft),para('PROJECTS',8,color=soft)],[para(f'{total:.2f} h',26,'Display'),para(len(entries),26,'Display'),para(sum(pid!='__none__' for pid in groups),26,'Display')]],colWidths=[230,150,131],cornerRadii=[8,8,8,8])
    stats.setStyle(TableStyle([('BACKGROUND',(0,0),(-1,-1),HexColor('#f4f0e8')),('TOPPADDING',(0,0),(-1,-1),10),('BOTTOMPADDING',(0,0),(-1,-1),10)]))
    story += [stats,Spacer(1,20),para('Time by project',16,'Display'),Spacer(1,10)]
    if not groups:story.append(para('No recorded time in this payment cycle.'))
    for pid,es in groups.items():
        m=meta.get(pid,{});name=m.get('name') or es[0].get('projectName') or 'No project';hours=sum(e['durationSeconds'] for e in es)/3600;kind=m.get('billing_type','other')
        block=[para(name,12,'Bold'),para('FIXED PROJECT' if kind=='fixed' else 'SLA' if kind=='sla' else 'RECORDED EFFORT',8,color=soft)]
        if kind=='sla':
            allowance=m.get('allowance_hours')
            if allowance is None or not math.isfinite(allowance) or allowance<0:raise ValueError('SLA requires confirmed nonnegative allowance_hours')
            included=min(hours,allowance);extra=max(0,hours-allowance)
            block += [para(f'{hours:.2f} h recorded | {allowance:.2f} h included | {extra:.2f} h extra to bill',10,'Bold'),Chart([(included,orange),(extra,red)],max(hours,allowance),allowance),para('Orange: included allowance | Red: additional chargeable time',8,color=soft)]
        else:
            custom=sum(e['durationSeconds'] for e in es if 'develop' in (e.get('taskName') or '').lower())/3600
            unknown=sum(e['durationSeconds'] for e in es if not any(e.get(k) for k in ['taskName','ticketName','notes']))/3600
            other=max(0,hours-custom-unknown);scale=max(5,math.ceil(hours/5)*5)
            block += [para(f'{hours:.2f} h recorded this reporting cycle',14,'Bold'),Chart([(custom,orange),(other,soft),(unknown,'#b8b0a4')],scale,axis=True),para(f'Development {custom:.2f}h | Other activities {other:.2f}h | Undescribed {unknown:.2f}h',8,color=soft)]
            if kind=='fixed':
                lo,hi=m.get('min_hours'),m.get('max_hours')
                block += [para(f'Project estimates: minimum {lo:g}h / maximum {hi:g}h' if lo is not None and hi is not None else 'Project Min / Max hours remain unconfirmed.',8,color=soft)]
                cumulative=m.get('total_hours_to_period_end')
                if cumulative is not None:block.append(para(f'Cumulative effort through cycle end: {cumulative:.2f}h',8,color=soft))
        block.append(Spacer(1,18));story.append(KeepTogether(block))
    if entries:
        story += [PageBreak(),para('What we worked on',24,'Display'),para(dates,11,color=soft),Spacer(1,16)]
        for pid,es in groups.items():
            name=meta.get(pid,{}).get('name') or es[0].get('projectName') or 'No project'
            rows=[[para(name,11,'Bold'),'',''],[para('DATE',8,color=soft),para('ACTIVITY',8,color=soft),para('HOURS',8,color=soft)]]
            for e in es:
                task=' / '.join(dict.fromkeys(t for t in (e.get('taskName'), e.get('ticketName')) if t));notes=(e.get('notes') or '').strip()
                desc=(task+' - '+notes if task and notes and notes.lower()!=task.lower() else notes or task or 'No activity description')
                rows.append([para(timestamp(e['timerStart']).astimezone(ZONE).strftime('%d %b'),8.5,color=soft),para(desc,8.5),para(f"{e['durationSeconds']/3600:.2f}",8.5,'Bold')])
            table=Table(rows,colWidths=[65,389,57],repeatRows=2,hAlign='LEFT',splitInRow=1)
            table.setStyle(TableStyle([('SPAN',(0,0),(-1,0)),('VALIGN',(0,0),(-1,-1),'TOP'),('LEFTPADDING',(0,0),(-1,-1),0),('RIGHTPADDING',(0,0),(-1,-1),6),('TOPPADDING',(0,0),(-1,-1),2),('BOTTOMPADDING',(0,0),(-1,-1),2),('LINEBELOW',(0,1),(-1,-1),.35,HexColor('#e5dfd6'))]))
            story += [table]
    args.output.parent.mkdir(parents=True,exist_ok=True)
    doc=SimpleDocTemplate(str(args.output),pagesize=(595.28,841.89),leftMargin=42,rightMargin=42,topMargin=145,bottomMargin=72,title=f'{args.client} | {label} reporting cycle',author='Flying Web Solutions')
    doc.build(story,onFirstPage=page,onLaterPages=page,canvasmaker=NumberedCanvas)
    print(json.dumps({'output':str(args.output.resolve()),'entries':len(entries),'seconds':sum(e['durationSeconds'] for e in entries),'hours':total}))

if __name__=='__main__':main()
